# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.Lock.Yarn do
  @moduledoc "Reads `yarn.lock` (see `SdmapNpm.Lock`)."

  alias SdmapNpm.Lock

  @needs ["dependencies", "optionalDependencies"]

  @doc false
  @spec parse(binary()) :: {:ok, Lock.t()} | {:error, :invalid}
  def parse(content) do
    {entries, berry?} =
      if content =~ ~r/^__metadata:/m, do: {yaml(content), true}, else: {classic(content), false}

    groups =
      Enum.group_by(entries, fn {[key | _], _} -> key end, fn {[_ | rest], v} -> {rest, v} end)

    found =
      for {requests, fields} <- groups,
          requests != "__metadata",
          do: entry(requests, fields, berry?)

    if content =~ ~r/^# yarn lockfile v1|^__metadata:/m do
      {:ok,
       %Lock{
         format: :yarn,
         packages: for({key, _, %{} = package} <- found, into: %{}, do: {key, package}),
         index:
           for(
             {key, requests, package} <- found,
             target = if(is_map(package), do: {:package, key}, else: package),
             request <- requests,
             into: %{},
             do: {request, target}
           )
       }}
    else
      {:error, :invalid}
    end
  end

  defp entry(key, fields, berry?) do
    fields = Map.new(fields)
    requests = key |> String.split(",") |> Enum.map(&unquoted/1)
    resolution = fields[["resolution"]] || hd(requests)

    needs =
      for {[group, name], range} <- fields, group in @needs, is_binary(range) do
        # Later versions mark an optional package beside the others.
        optional? = fields[["dependenciesMeta", name, "optional"]] == "true"
        {name, range, group == "optionalDependencies" or optional?}
      end

    case split(resolution) do
      {_name, "workspace:" <> folder} when berry? ->
        {key, requests, {:folder, if(folder == ".", do: "", else: folder)}}

      {name, range} ->
        package = %{
          name: real_name(name, range, berry?),
          version: fields[["version"]],
          license: nil,
          needs:
            needs |> Enum.sort_by(&{elem(&1, 0), not elem(&1, 2)}) |> Enum.uniq_by(&elem(&1, 0))
        }

        {key, requests, package}
    end
  end

  # In yarn 1 a request such as `a@npm:lodash@^4` installs another package
  # under the name `a`. Later versions name the package in `resolution`.
  defp real_name(_name, "npm:" <> request, false), do: request |> split() |> elem(0)
  defp real_name(name, _range, _berry?), do: name

  # A name may begin with `@`, so the range follows the next one.
  defp split("@" <> rest) do
    {name, range} = split(rest)
    {"@" <> name, range}
  end

  defp split(request) do
    case String.split(request, "@", parts: 2) do
      [name, range] -> {name, range}
      [name] -> {name, ""}
    end
  end

  defp yaml(content) do
    {entries, _problems} = SdmapYaml.entries(content)
    for e <- entries, do: {e.path, e.value}
  end

  # Yarn 1 has a format of its own: a line without indentation names the
  # requests, the next level its fields, the one below what a field lists.
  defp classic(content) do
    content
    |> String.split(["\r\n", "\n"])
    |> Enum.reduce({nil, nil, []}, &line/2)
    |> elem(2)
  end

  defp line("#" <> _, state), do: state

  defp line("    " <> field, {key, group, found}) when group != nil do
    case field(field) do
      [name, value] -> {key, group, [{[key, group, name], value} | found]}
      _ -> {key, group, found}
    end
  end

  defp line("  " <> field, {key, _group, found}) when key != nil do
    case field(field) do
      [name, value] -> {key, nil, [{[key, name], value} | found]}
      [name] -> {key, String.trim_trailing(name, ":"), found}
      _ -> {key, nil, found}
    end
  end

  defp line(text, {_, _, found}) do
    if String.ends_with?(text, ":"),
      do: {String.trim_trailing(text, ":"), nil, found},
      else: {nil, nil, found}
  end

  defp field(text) do
    for part <- Regex.run(~r/\A("[^"]*"|\S+)(?:\s+(.*))?\z/s, text, capture: :all_but_first) || [],
        do: unquoted(part)
  end

  defp unquoted(text), do: text |> String.trim() |> String.trim("\"")

  @doc false
  @spec target(Lock.t(), String.t(), String.t()) ::
          {:package, Lock.key()} | {:folder, String.t()} | nil
  def target(lock, name, range),
    do: lock.index["#{name}@#{range}"] || lock.index["#{name}@npm:#{range}"]
end
