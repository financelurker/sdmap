# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.Lock.Npm do
  @moduledoc "Reads `package-lock.json` (see `SdmapNpm.Lock`)."

  alias SdmapNpm.Lock

  # Deeper places in node_modules are left out: each level is a lookup for
  # every request of a package there.
  @max_depth 64

  @doc false
  @spec parse(binary()) :: {:ok, Lock.t()} | {:error, :invalid}
  def parse(content) do
    case JSON.decode(content) do
      {:ok, %{"packages" => %{} = packages}} -> {:ok, lock(Enum.flat_map(packages, &entry/1))}
      {:ok, %{"dependencies" => %{} = nested}} -> {:ok, lock(nested(nested, "", 1))}
      {:ok, %{"lockfileVersion" => _}} -> {:ok, lock([])}
      _ -> {:error, :invalid}
    end
  end

  defp lock(entries) do
    %Lock{
      format: :npm,
      packages: for({key, %{} = package} <- entries, into: %{}, do: {key, package}),
      index: for({key, {:folder, _} = folder} <- entries, into: %{}, do: {key, folder})
    }
  end

  # An entry outside of node_modules is a folder of the project.
  defp entry({key, %{"link" => true, "resolved" => folder}}) when is_binary(folder),
    do: [{key, {:folder, folder}}]

  defp entry({key, %{} = value}) do
    case String.split(key, "node_modules/") do
      [_] -> []
      parts when length(parts) > @max_depth -> []
      parts -> [{key, package(text(value["name"]) || List.last(parts), value)}]
    end
  end

  defp entry(_), do: []

  defp package(name, value) do
    %{
      name: name,
      version: text(value["version"]),
      license: text(value["license"]),
      needs: needs(value, ["optionalDependencies", "dependencies", "peerDependencies"])
    }
  end

  defp needs(value, fields) do
    meta = map(value["peerDependenciesMeta"])

    for(
      field <- fields,
      {name, range} <- map(value[field]),
      is_binary(range),
      do: {name, range, field == "optionalDependencies" or map(meta[name])["optional"] == true}
    )
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.sort()
  end

  # Version 1 nests the packages in those that hold them.
  defp nested(_packages, _place, depth) when depth > @max_depth, do: []

  defp nested(packages, place, depth) do
    Enum.flat_map(packages, fn {name, value} ->
      key = place <> "node_modules/" <> name

      case value do
        %{"version" => "file:" <> folder} ->
          [
            {key, {:folder, folder}}
            | nested(map(value["dependencies"]), folder <> "/", depth + 1)
          ]

        %{"version" => "npm:" <> alias_of} ->
          {real, version} = split_version(alias_of)
          old(key, real, %{value | "version" => version}, depth)

        %{} ->
          old(key, name, value, depth)

        _ ->
          []
      end
    end)
  end

  defp old(key, name, value, depth) do
    package = %{package(name, value) | needs: needs(value, ["requires"])}
    [{key, package} | nested(map(value["dependencies"]), key <> "/", depth + 1)]
  end

  defp split_version(text) do
    case Regex.run(~r/\A(.+)@([^@]*)\z/s, text) do
      [_, name, version] -> {name, version}
      nil -> {text, nil}
    end
  end

  defp map(%{} = map), do: map
  defp map(_), do: %{}

  defp text(text) when is_binary(text), do: text
  defp text(_), do: nil

  @doc false
  @spec target(Lock.t(), Lock.key() | {:folder, String.t()}, String.t()) ::
          {:package, Lock.key()} | {:folder, String.t()} | nil
  def target(lock, from, name) do
    Enum.find_value(places(from), fn place ->
      key = place <> "node_modules/" <> name

      cond do
        Map.has_key?(lock.packages, key) -> {:package, key}
        folder = lock.index[key] -> folder
        true -> nil
      end
    end)
  end

  # The folders that hold a node_modules for `from`, from the inside out.
  defp places({:folder, ""}), do: [""]

  defp places({:folder, folder}) do
    parents =
      folder |> Path.split() |> Enum.take(@max_depth) |> Enum.scan("", &(&2 <> &1 <> "/"))

    Enum.reverse(["" | parents])
  end

  defp places(key) do
    [folder | packages] = String.split(key, "node_modules/")

    inside =
      packages
      |> Enum.map(&(String.trim_trailing(&1, "/") <> "/"))
      |> Enum.scan(folder, &(&2 <> "node_modules/" <> &1))

    Enum.reverse(inside) ++ places({:folder, String.trim_trailing(folder, "/")})
  end
end
