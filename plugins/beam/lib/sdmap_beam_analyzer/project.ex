# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Project do
  @moduledoc """
  The project that a release was built from, by the files of Mix, Rebar and
  Hex in the sources of type `source_code`: which applications are its own,
  which libraries it names, and what is known of these.

  A release says which libraries run, each with its version. The project
  says where they come from, under which licenses, and what only its
  development needs. Where the two name another version, the release counts
  and a warning says so.
  """

  alias SdmapBeamAnalyzer.Project.{MixFile, RebarFile}
  alias SdmapSdk.{Analyzer.Input, Diagnostic}

  @typedoc """
  A library that a project names. Its scope is `runtime`, `build` if the
  application does not start it, `development` if a release does without it,
  or `nil` if that is not known.
  """
  @type dependency :: %{
          app: String.t(),
          scope: String.t() | nil,
          optional?: boolean(),
          local?: boolean(),
          purl: String.t() | nil
        }

  @typedoc """
  What a file says of a project or a library; `together?` if it stands for
  the applications in folders below it.
  """
  @type described :: %{
          app: String.t() | nil,
          version: String.t() | nil,
          licenses: [String.t()],
          together?: boolean(),
          releases: [String.t()],
          dependencies: [dependency()]
        }

  @typedoc "A library in a lock file, with the applications that it needs and whether it can do without."
  @type locked :: %{
          version: String.t() | nil,
          purl: String.t() | nil,
          needs: [{String.t(), optional? :: boolean()}]
        }

  @typedoc """
  A lock file and a folder by their source and path, and everything that
  is known: the projects by folder, the lock files by folder, and what
  files say of an application, the most telling first.
  """
  @type place :: {source :: String.t(), folder :: String.t()}
  @type t :: %{
          projects: %{place() => map()},
          locks: %{place() => %{String.t() => locked()}},
          known: %{String.t() => [map()]}
        }

  @doc "Reads the project files in the input."
  @spec read(Input.t()) :: {t(), [Diagnostic.t()]}
  def read(input) do
    files =
      for source <- input.sources,
          source.type == "source_code",
          item <- source.items,
          kind = kind(Path.basename(item.key)),
          do: {source.id, item.key, kind}

    results =
      for {source, path, kind} <- Enum.sort(files) do
        with {:ok, content} <- input.read.(source, path),
             true <- String.valid?(content) || {:error, :encoding},
             {:ok, read} <- parse(kind, content) do
          {:ok, {kind, source, path, read}}
        else
          {:error, %Diagnostic{} = diagnostic} -> {:error, diagnostic}
          {:error, reason} -> {:error, unreadable(reason, source, path)}
        end
      end

    {for({:ok, one} <- results, do: one) |> gather(), for({:error, one} <- results, do: one)}
  end

  defp kind("mix.exs"), do: :mix
  defp kind("mix.lock"), do: :mix_lock
  defp kind("rebar.config"), do: :rebar
  defp kind("rebar.lock"), do: :rebar_lock
  defp kind("hex_metadata.config"), do: :metadata
  defp kind(name), do: if(String.ends_with?(name, ".app.src"), do: :app_src)

  defp parse(:mix, text), do: MixFile.project(text)
  defp parse(:mix_lock, text), do: MixFile.lock(text)
  defp parse(:rebar, text), do: RebarFile.project(text)
  defp parse(:rebar_lock, text), do: RebarFile.lock(text)
  defp parse(:app_src, text), do: RebarFile.application(text)

  defp parse(:metadata, text) do
    with {:ok, described, purl} <- RebarFile.metadata(text), do: {:ok, {described, purl}}
  end

  defp unreadable(reason, source, path) do
    message =
      case reason do
        :encoding -> "the file is not in UTF-8"
        {:syntax, line} when line != nil -> "the file cannot be parsed from line #{line} on"
        _ -> "the file cannot be parsed"
      end

    Diagnostic.warning(:unreadable_project_file, message <> "; the map does without it", %{
      "source" => source,
      "item" => path
    })
  end

  defp gather(files) do
    by_kind = Enum.group_by(files, &elem(&1, 0), &Tuple.delete_at(&1, 0))
    of = fn kind -> by_kind[kind] || [] end

    # An application of Rebar has its .app.src file in its folder src/.
    apps = for {source, path, read} <- of.(:app_src), do: {source, Path.dirname(path), read}
    places = apps |> places() |> Map.merge(places(of.(:rebar)), &rebar/3)

    projects =
      for {{_, folder} = place, {path, read}} <- Map.merge(places, places(of.(:mix))),
          not fetched?(folder),
          into: %{},
          do: {place, Map.merge(read, %{file: path, place: place})}

    locks = places(of.(:rebar_lock) ++ of.(:mix_lock))

    %{
      projects: projects,
      locks: Map.new(locks, fn {place, {_path, read}} -> {place, read} end),
      known: known(of.(:metadata), of.(:mix) ++ of.(:app_src))
    }
  end

  # What the files say by the folder that they are in.
  defp places(files) do
    for {source, path, read} <- files,
        into: %{},
        do: {{source, folder(Path.dirname(path))}, {path, read}}
  end

  # The .app.src file names the application, rebar.config what it needs.
  defp rebar(_place, {_, app}, {path, read}),
    do: {path, %{app | releases: read.releases, dependencies: read.dependencies}}

  defp known(metadata, others) do
    (for({_, _, {read, purl}} <- metadata, do: Map.put(read, :purl, purl)) ++
       for({_, _, read} <- others, do: Map.put(read, :purl, nil)))
    |> Enum.reject(&(&1.app == nil))
    |> Enum.group_by(& &1.app)
  end

  defp folder("."), do: ""
  defp folder(folder), do: folder

  # Libraries of others, as Mix and Rebar fetch them.
  defp fetched?(folder), do: String.starts_with?(folder, ["deps/", "_build/"])

  @doc """
  The own projects of a release with these applications, sorted by place:
  those of its applications, and those that stand for some of them.
  """
  @spec own(t(), MapSet.t(String.t())) :: [map()]
  def own(project, apps) do
    own = for {_, one} <- project.projects, one.app in apps, do: one

    above =
      for %{place: {source, folder}} <- own,
          folder <- above(folder),
          uniq: true,
          do: {source, folder}

    together =
      for place <- above, one = project.projects[place], one.app == nil and one.together?, do: one

    Enum.sort_by(own ++ together, & &1.place)
  end

  @doc "The place of the lock file for the project in a folder: there, or the next above it."
  @spec lock(t(), place()) :: place() | nil
  def lock(project, {source, folder}) do
    Enum.find_value(above(folder), fn folder ->
      if is_map_key(project.locks, {source, folder}), do: {source, folder}
    end)
  end

  # A folder and those above it, the next first.
  defp above(""), do: [""]
  defp above(folder), do: [folder | above(folder |> Path.dirname() |> folder())]
end
