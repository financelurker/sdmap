# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Sources do
  @moduledoc """
  The source files of the modules of a release, and the paths of the
  machine that compiled it.

  Code often holds the path of its own source as it was on that machine,
  such as `/home/ci/shop/lib/shop/order.ex`: in the metadata of a log
  message, or from `__DIR__`. Such a path says where the release was
  built, not what it uses when it runs. `built/1` finds these paths by
  the source files that the modules record and gives the part below the
  project (`lib/shop/order.ex`), so that the map has no path of the
  machine and is the same wherever the release was built.
  """

  alias SdmapBeam.Module

  @doc """
  The path of a module's source file in its project: as it is if it is
  relative, and from the last folder of the application `app` that holds
  a `src` or `lib` if it is absolute, as some builds of Erlang code
  record it. `nil` if it is not known, or leads out of the project.

      iex> SdmapBeamAnalyzer.Sources.in_project("lib/shop/order.ex", "shop")
      "lib/shop/order.ex"
      iex> SdmapBeamAnalyzer.Sources.in_project("/home/ci/deps/ezlib/src/ezlib.erl", "ezlib")
      "src/ezlib.erl"
      iex> SdmapBeamAnalyzer.Sources.in_project("/home/ci/otp/gen_server.ex", "shop")
      nil
      iex> SdmapBeamAnalyzer.Sources.in_project("../src/shop.erl", "shop")
      nil
  """
  @spec in_project(String.t() | nil, String.t()) :: String.t() | nil
  def in_project(path, _app) when path in [nil, ""], do: nil

  def in_project(path, app) do
    segments = Path.split(path)

    cond do
      ".." in segments -> nil
      Path.type(path) == :relative -> path
      true -> below(Enum.reverse(segments), app, [])
    end
  end

  defp below([app, _ | _], app, [folder | _] = path) when folder in ["src", "lib"],
    do: Path.join(path)

  defp below([segment | rest], app, path), do: below(rest, app, [segment | path])
  defp below([], _app, _path), do: nil

  @doc """
  The absolute paths in the literals of `modules` (each with the name of
  its application) that are paths of the machine that compiled them, with
  the part below the project: those that end in a source file of a module,
  and those in the same projects whose folder holds source files. A folder
  right below a project, such as `/app/lib`, is not one of them, as the
  release may use a folder of that name when it runs.
  """
  @spec built([{String.t(), Module.t()}]) :: %{String.t() => String.t()}
  def built(modules) do
    files =
      for {app, module} <- modules,
          file <- [module.source_file | module.files],
          path = in_project(file, app),
          path != nil,
          into: MapSet.new(),
          do: Path.split(path)

    folders = for file <- files, folder <- folders(file), into: MapSet.new(), do: folder
    paths = for {_app, module} <- modules, path <- module.paths, uniq: true, do: path

    sources =
      for path <- paths,
          {root, file} <- [split(Path.split(path), [], &(&1 in files))],
          do: {path, root, file}

    roots = MapSet.new(sources, &elem(&1, 1))
    found = Map.new(sources, fn {path, _root, file} -> {path, Path.join(file)} end)

    for path <- paths, not is_map_key(found, path), into: found do
      case split(Path.split(path), [], &in_folder?(&1, folders)) do
        {root, rest} -> {path, if(root in roots, do: Path.join(rest), else: path)}
        nil -> {path, path}
      end
    end
    |> Map.reject(fn {path, part} -> path == part end)
  end

  # The folders above a file, but for the first, such as `lib/shop` and
  # `lib/shop/web` of `lib/shop/web/page.ex`.
  defp folders([first, second | rest]) when rest != [] do
    rest
    |> Enum.drop(-1)
    |> Enum.scan([second, first], &[&1 | &2])
    |> then(&[[second, first] | &1])
    |> Enum.map(&Enum.reverse/1)
  end

  defp folders(_file), do: []

  defp in_folder?(path, folders), do: path in folders or Enum.drop(path, -1) in folders

  # The path in two parts, the second the longest one that `found?` holds
  # for.
  defp split([segment | rest], root, found?) do
    if root != [] and found?.([segment | rest]),
      do: {Enum.reverse(root), [segment | rest]},
      else: split(rest, [segment | root], found?)
  end

  defp split([], _root, _found?), do: nil
end
