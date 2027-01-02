# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.Files do
  @moduledoc """
  Finds the files of a project folder that say how it is built, and its
  code: TypeScript, JavaScript and HTML.

  Installed packages (`node_modules`), hidden folders and the usual folders
  of build results beside a `package.json` or `project.json` are not
  entered, and no symbolic link is followed.
  """

  @code ~w(.ts .tsx .mts .cts .js .jsx .mjs .cjs .html)
  @projects ~w(package.json project.json ng-package.json)
  @root ~w(angular.json .angular.json workspace.json nx.json) ++ ~w(pnpm-workspace.yaml)
  @outputs ~w(dist out-tsc coverage)
  @max_depth 64
  @max_files 100_000

  @typedoc "What a walk found: the files with their sizes, and what it left out."
  @type found :: %{files: [{String.t(), non_neg_integer()}], links: [String.t()], cut: boolean()}

  @doc """
  The files below `root`, sorted by their path: those of a project, or
  those whose path `wanted?` takes.
  """
  @spec walk(Path.t(), (String.t() -> boolean())) :: found()
  def walk(root, wanted? \\ &project?/1) do
    state = {[], [], 0, false}
    {files, links, _count, cut} = folder({root, wanted?}, "", @max_depth, state)
    %{files: Enum.sort(files), links: Enum.sort(links), cut: cut}
  end

  defp folder(_from, _path, 0, {files, links, count, _cut}),
    do: {files, links, count, true}

  defp folder({root, _} = from, path, depth, state) do
    case File.ls(Path.join(root, path)) do
      {:ok, names} ->
        # Elsewhere, such a folder may hold code: `src/app/coverage`.
        built =
          if Enum.any?(names, &(&1 in ~w(package.json project.json))), do: @outputs, else: []

        (names -- built)
        |> Enum.sort()
        |> Enum.reduce(state, &entry(from, Path.join(path, &1), &1, depth, &2))

      {:error, _} ->
        state
    end
  end

  defp entry(_from, _path, _name, _depth, {files, links, count, _cut})
       when count >= @max_files,
       do: {files, links, count, true}

  defp entry({root, wanted?} = from, path, name, depth, {files, links, count, cut} = state) do
    case File.lstat(Path.join(root, path)) do
      {:ok, %File.Stat{type: :directory}} ->
        if name == "node_modules" or String.starts_with?(name, "."),
          do: state,
          else: folder(from, path, depth - 1, state)

      {:ok, %File.Stat{type: :regular, size: size}} ->
        if wanted?.(path), do: {[{path, size} | files], links, count + 1, cut}, else: state

      {:ok, %File.Stat{type: :symlink}} ->
        if name == "node_modules", do: state, else: {files, [path | links], count, cut}

      _ ->
        state
    end
  end

  defp project?(path) do
    name = Path.basename(path)

    code?(path) or name in @projects or (path == name and name in @root) or
      (String.starts_with?(name, "tsconfig") and Path.extname(name) == ".json")
  end

  @doc "Tells code from the files that say how the project is built."
  @spec code?(String.t()) :: boolean()
  def code?(path), do: Path.extname(path) in @code
end
