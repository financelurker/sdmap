# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFlyway.Migrations do
  @moduledoc """
  Flyway's SQL migrations in the order in which Flyway applies them.

  A versioned migration is named `V<version>__<description>.sql`, a
  repeatable one `R__<description>.sql`. Versions are compared part by
  part as numbers (`1.10` after `1.9`, `10` after `2`); `_` separates parts
  like `.`. Repeatable migrations follow all versioned ones, ordered by
  description. Other files are not migrations.
  """

  @typedoc "A migration file."
  @type migration :: %{
          path: String.t(),
          kind: :versioned | :repeatable,
          version: [non_neg_integer()] | nil,
          description: String.t()
        }

  @doc ~S"""
  Reads the name of a migration file from its path.

      iex> SdmapFlyway.Migrations.parse("db/migration/V1_2__add_status.sql")
      {:ok, %{path: "db/migration/V1_2__add_status.sql", kind: :versioned, version: [1, 2], description: "add status"}}

      iex> SdmapFlyway.Migrations.parse("db/migration/R__views.sql")
      {:ok, %{path: "db/migration/R__views.sql", kind: :repeatable, version: nil, description: "views"}}

      iex> SdmapFlyway.Migrations.parse("db/migration/Vx__bad.sql")
      {:error, :invalid_version}

      iex> SdmapFlyway.Migrations.parse("db/migration/README.md")
      :ignore
  """
  @spec parse(String.t()) :: {:ok, migration()} | {:error, :invalid_version} | :ignore
  def parse(path) do
    name = Path.basename(path)

    case Regex.run(~r/\A([VR])([^_]*(?:_[^_]+)*?)__(.+)\.sql\z/, name) do
      [_, "R", "", description] ->
        {:ok, migration(path, :repeatable, nil, description)}

      [_, "V", version, description] ->
        case version(version) do
          {:ok, parts} -> {:ok, migration(path, :versioned, parts, description)}
          :error -> {:error, :invalid_version}
        end

      _ ->
        :ignore
    end
  end

  defp migration(path, kind, version, description),
    do: %{
      path: path,
      kind: kind,
      version: version,
      description: String.replace(description, "_", " ")
    }

  defp version(text) do
    parts = String.split(text, [".", "_"])

    if parts != [] and Enum.all?(parts, &Regex.match?(~r/\A[0-9]{1,18}\z/, &1)),
      do: {:ok, Enum.map(parts, &String.to_integer/1)},
      else: :error
  end

  @doc """
  Sorts migrations into the order of application: versioned by version
  (trailing zero parts do not count, so `1.0` equals `1`), then
  repeatable by description; equal ones by path.
  """
  @spec sort([migration()]) :: [migration()]
  def sort(migrations), do: Enum.sort_by(migrations, &order/1)

  defp order(%{kind: :versioned} = m), do: {0, normalize(m.version), "", m.path}
  defp order(%{kind: :repeatable} = m), do: {1, [], m.description, m.path}

  @doc """
  The normalized version of a migration: without trailing zero parts.
  Two versioned migrations with the same normalized version clash.
  """
  @spec normalize([non_neg_integer()]) :: [non_neg_integer()]
  def normalize(version),
    do: version |> Enum.reverse() |> Enum.drop_while(&(&1 == 0)) |> Enum.reverse()
end
