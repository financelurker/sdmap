# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Project.RebarFile do
  @moduledoc """
  What `rebar.config`, `rebar.lock`, the `.app.src` file of an application
  and the `hex_metadata.config` of a package of Hex say. All are Erlang
  terms (`SdmapBeam.TermText`); a `rebar.config.script` is not run.
  """

  alias SdmapBeam.{Term, TermText}
  alias SdmapBeamAnalyzer.Project
  alias SdmapBeamAnalyzer.Project.Package

  @doc """
  The project that the text of a `rebar.config` describes. What only a
  profile or a plugin needs is for development: a profile of its own, such
  as `test`, has libraries that `rebar.lock` does not know.
  """
  @spec project(String.t()) :: {:ok, Project.described()} | {:error, TermText.reason()}
  def project(text) do
    with {:ok, terms} <- TermText.read(text) do
      options = properties(terms)
      profiles = for {:tuple, [_, list]} <- list(options["profiles"]), do: properties(list)

      development =
        list(options["plugins"]) ++
          list(options["project_plugins"]) ++ Enum.flat_map(profiles, &list(&1["deps"]))

      {:ok,
       %{
         app: nil,
         version: nil,
         licenses: [],
         together?: true,
         releases:
           [options | profiles] |> Enum.flat_map(&releases(list(&1["relx"]))) |> Enum.uniq(),
         dependencies:
           dependencies(list(options["deps"]), "runtime") ++
             dependencies(development, "development")
       }}
    end
  end

  defp releases(relx),
    do: for({:tuple, [{:atom, "release"}, {:tuple, [{:atom, name} | _]} | _]} <- relx, do: name)

  defp dependencies(list, scope) do
    for one <- list, {app, purl} <- List.wrap(dependency(one)) do
      %{app: app, scope: scope, optional?: false, local?: false, purl: purl}
    end
  end

  defp dependency({:atom, app}), do: {app, Package.hex(app, nil, "hexpm")}
  defp dependency({:tuple, [{:atom, app}]}), do: dependency({:atom, app})

  defp dependency({:tuple, [{:atom, app}, from]}) do
    cond do
      match?({:ok, _}, Term.text(from)) -> dependency({:atom, app})
      purl = from(app, from) -> {app, purl}
      true -> nil
    end
  end

  defp dependency({:tuple, [{:atom, _} = app, version, from]}) do
    if match?({:ok, _}, Term.text(version)), do: dependency({:tuple, [app, from]})
  end

  defp dependency(_term), do: nil

  defp from(_app, {:tuple, [{:atom, "pkg"}, {:atom, package}]}),
    do: Package.hex(package, nil, "hexpm")

  defp from(app, {:tuple, [{:atom, "git"}, url | _]}) do
    if url = text(url), do: Package.git(app, url, nil)
  end

  defp from(_app, _from), do: nil

  @doc "The libraries of the text of a `rebar.lock`, by application."
  @spec lock(String.t()) :: {:ok, %{String.t() => Project.locked()}} | {:error, TermText.reason()}
  def lock(text) do
    with {:ok, terms} <- TermText.read(text) do
      entries =
        case terms do
          [{:tuple, [_version, entries]} | _] when is_list(entries) -> entries
          [entries | _] when is_list(entries) -> entries
          _ -> []
        end

      {:ok,
       for(
         {:tuple, [app, from, _level]} <- entries,
         is_binary(app),
         one = locked(app, from),
         into: %{},
         do: {app, one}
       )}
    end
  end

  defp locked(_app, {:tuple, [{:atom, "pkg"}, package, version | _]})
       when is_binary(package) and is_binary(version),
       do: %{version: version, purl: Package.hex(package, version, "hexpm"), needs: []}

  defp locked(app, {:tuple, [{:atom, "git"}, url, {:tuple, [{:atom, "ref"}, revision]} | _]}) do
    with {:ok, url} <- Term.text(url),
         {:ok, revision} <- Term.text(revision),
         do: %{version: nil, purl: Package.git(app, url, revision), needs: []},
         else: (_ -> nil)
  end

  defp locked(_app, _from), do: nil

  @doc "The application that the text of an `.app.src` file describes."
  @spec application(String.t()) :: {:ok, Project.described()} | {:error, TermText.reason()}
  def application(text) do
    case TermText.read(text) do
      {:ok, [{:tuple, [{:atom, "application"}, {:atom, app}, properties]}]} ->
        properties = properties(properties)
        {:ok, described(app, properties["vsn"], properties["licenses"])}

      {:ok, _} ->
        {:error, {:syntax, 1}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "The package that the text of a `hex_metadata.config` describes, with its purl."
  @spec metadata(String.t()) ::
          {:ok, Project.described(), purl :: String.t() | nil} | {:error, TermText.reason()}
  def metadata(text) do
    with {:ok, terms} <- TermText.read(text) do
      properties = properties(terms)
      name = text(properties["name"])
      app = text(properties["app"]) || name
      described = described(app, properties["version"], properties["licenses"])

      {:ok, described,
       if(name && described.version, do: Package.hex(name, described.version, "hexpm"))}
    end
  end

  defp described(app, version, licenses) do
    %{
      app: app,
      version: text(version),
      licenses: for(one <- list(licenses), text = text(one), do: text),
      together?: false,
      releases: [],
      dependencies: []
    }
  end

  defp properties(terms) do
    for {:tuple, [key, value]} <- list(terms), name = key(key), into: %{}, do: {name, value}
  end

  defp key({:atom, name}), do: name
  defp key(name) when is_binary(name), do: name
  defp key(_term), do: nil

  defp list(list) when is_list(list), do: list
  defp list(_term), do: []

  defp text(nil), do: nil

  defp text(term) do
    case Term.text(term) do
      {:ok, text} -> text
      :error -> nil
    end
  end
end
