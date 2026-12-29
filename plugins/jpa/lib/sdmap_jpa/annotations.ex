# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.Annotations do
  @moduledoc """
  The parts of mapping files as the annotations of JPA that say the same,
  shared by `SdmapJpa.OrmMapping` and `SdmapJpa.HbmMapping`.
  """

  @jpa "jakarta.persistence."

  @doc "The annotation `simple` of JPA with its values, without those that are not given."
  @spec ann(String.t(), Enumerable.t()) :: map()
  def ann(simple, values) do
    %{
      "type" => @jpa <> simple,
      "values" => values |> Enum.reject(fn {_, v} -> v in [nil, []] end) |> Map.new()
    }
  end

  @doc "A constant of an enumeration of JPA as the value of an annotation."
  @spec constant(String.t(), String.t()) :: map()
  def constant(enum, value), do: %{"enum" => @jpa <> enum, "constant" => value}

  @doc "A text without space around it; `nil` if nothing is left."
  @spec text(String.t() | nil) :: String.t() | nil
  def text(nil), do: nil

  def text(s) do
    case String.trim(s) do
      "" -> nil
      t -> t
    end
  end

  @doc "The full name of a class of a mapping file with the default `package`."
  @spec qualified(String.t() | nil, String.t() | nil) :: String.t() | nil
  def qualified(nil, _package), do: nil

  def qualified(class, package) do
    case text(class) do
      nil ->
        nil

      name ->
        if String.contains?(name, ".") or package == nil, do: name, else: package <> "." <> name
    end
  end
end
