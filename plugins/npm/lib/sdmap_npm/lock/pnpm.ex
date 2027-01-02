# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.Lock.Pnpm do
  @moduledoc "Reads `pnpm-lock.yaml` (see `SdmapNpm.Lock`)."

  alias SdmapNpm.Lock

  @needs ["dependencies", "optionalDependencies", "devDependencies"]

  @doc false
  @spec parse(binary()) :: {:ok, Lock.t()} | {:error, :invalid}
  def parse(content) do
    {entries, _problems} = SdmapYaml.entries(content)
    entries = for e <- entries, do: {e.path, e.value}

    if Enum.any?(entries, &match?({["lockfileVersion"], _}, &1)) do
      unused = if Enum.any?(entries, &match?({["snapshots" | _], _}, &1)), do: "packages"
      found = for {[top | _], _} = entry <- entries, top != unused, one <- entry(entry), do: one
      keys = for {:package, key} <- found, uniq: true, do: key
      requests = for {:request, from, name, to, group} <- found, do: {from, name, to, group}

      needs =
        for(
          {key, name, _, group} <- requests,
          is_binary(key),
          do: {key, {name, "", group == "optionalDependencies"}}
        )
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

      {:ok,
       %Lock{
         format: :pnpm,
         packages: Map.new(keys, &{&1, package(&1, Map.get(needs, &1, []))}),
         index: for({from, name, to, _} <- requests, into: %{}, do: {{from, name}, {name, to}})
       }}
    else
      {:error, :invalid}
    end
  end

  # Version 9 lists in `snapshots` what each package gets; before, it is
  # in `packages`. There, `packages` has the packages without their peers.
  defp entry({["importers", folder, group, name], to}) when group in @needs and is_binary(to),
    do: [{:request, folder(folder), name, to, group}]

  defp entry({["importers", folder, group, name, "version"], to})
       when group in @needs and is_binary(to),
       do: [{:request, folder(folder), name, to, group}]

  defp entry({[group, name], to}) when group in @needs and is_binary(to),
    do: [{:request, folder("."), name, to, group}]

  defp entry({[group, name, "version"], to}) when group in @needs and is_binary(to),
    do: [{:request, folder("."), name, to, group}]

  defp entry({[top, key, group, name], to})
       when top in ["packages", "snapshots"] and group in @needs and is_binary(to),
       do: [{:package, key}, {:request, key, name, to, group}]

  defp entry({[top, key | _], _}) when top in ["packages", "snapshots"], do: [{:package, key}]
  defp entry(_), do: []

  defp folder("."), do: {:folder, ""}
  defp folder(path), do: {:folder, path}

  defp package(key, needs) do
    {name, version} = split(key)
    %{name: name, version: version, license: nil, needs: Enum.sort(needs)}
  end

  # `/@a/b/1.0.0_peer@2.0.0`, `/@a/b@1.0.0(peer@2.0.0)` or the latter
  # without the slash.
  defp split(key) do
    key = key |> String.split("(", parts: 2) |> hd() |> String.trim_leading("/")

    case Regex.run(~r/\A((?:@[^\/@]+\/)?[^\/@]+)[\/@]([^_]*)/s, key) do
      [_, name, version] -> {name, version}
      nil -> {key, nil}
    end
  end

  @doc false
  @spec target(Lock.t(), Lock.key() | {:folder, String.t()}, String.t()) ::
          {:package, Lock.key()} | {:folder, String.t()} | nil
  def target(lock, from, name) do
    case lock.index[{from, name}] do
      nil -> nil
      {_, "link:" <> path} -> link(from, path)
      {name, to} -> package_target(lock, name, to)
    end
  end

  defp link({:folder, folder}, path) do
    parts = Path.split(Path.join(["/", folder, path]) |> Path.expand("/"))
    {:folder, parts |> tl() |> Enum.join("/")}
  end

  defp link(_package, _path), do: nil

  # The version alone, or the whole key where another package stands in.
  defp package_target(lock, name, to) do
    Enum.find_value([to, "#{name}@#{to}", "/#{name}@#{to}", "/#{name}/#{to}"], fn key ->
      if Map.has_key?(lock.packages, key), do: {:package, key}
    end)
  end
end
