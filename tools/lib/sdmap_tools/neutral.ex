# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Neutral do
  @moduledoc """
  Checks that outputs know no names of a technology.

  Analyzers say in the words of the specification what code does, and
  outputs only show it, so that a new language or framework changes no
  output. A package name in the code of an output (`java.util.List`,
  `org.springframework.…`) breaks this rule. Comments and docs may hold
  them.

  The names that are still there are in `@known`. The list may only get
  shorter: a name that is gone from the code must leave it too.
  """

  @scopes ~w(cli/lib libs/reach/lib libs/uml/lib plugins/json/lib plugins/mermaid/lib
             plugins/webmap/lib plugins/webmap/priv/app)

  # The names of packages, or the start of one (`"java."`). `org.example`
  # stands for the user's own code in help texts.
  @package ~r"""
  (?<![\w./@-])
  (?: (?:java|javax|jakarta|kotlin|scala|groovy|reactor|lombok)\.(?:[a-z]\w*(?:\.\w+)*|$)
    | (?!org\.example\.)(?:org|com|io)\.[a-z]\w*(?:\.\w+)+ )
  """x

  @known %{
    "libs/reach/lib/sdmap_reach/dispatch.ex" => ~w(
      java.lang.Boolean java.lang.Byte java.lang.Character java.lang.Class java.lang.Double
      java.lang.Float java.lang.Integer java.lang.Long java.lang.Object java.lang.Short
      java.lang.String
    ),
    "libs/uml/lib/sdmap_uml/requests.ex" => ~w(java.),
    "libs/uml/lib/sdmap_uml/structure.ex" => ~w(
      jakarta.persistence.Embeddable jakarta.persistence.Entity java.lang.Iterable
      java.lang.Object java.util.ArrayList java.util.Collection java.util.Deque
      java.util.HashMap java.util.HashSet java.util.Iterator java.util.LinkedHashMap
      java.util.LinkedHashSet java.util.LinkedList java.util.List java.util.Map
      java.util.NavigableMap java.util.NavigableSet java.util.Optional java.util.Queue
      java.util.Set java.util.SortedMap java.util.SortedSet java.util.TreeMap java.util.TreeSet
      java.util.concurrent.CompletableFuture java.util.concurrent.CompletionStage
      java.util.concurrent.ConcurrentHashMap java.util.concurrent.ConcurrentMap
      java.util.concurrent.Future java.util.stream.Stream javax.persistence.Embeddable
      javax.persistence.Entity org.neo4j.ogm.annotation.NodeEntity
      org.springframework.data.neo4j.core.schema.Node org.springframework.http.HttpEntity
      org.springframework.http.ResponseEntity reactor.core.publisher.Flux
      reactor.core.publisher.Mono
    )
  }

  @doc "The folders whose code is checked, relative to the repository root."
  @spec scopes() :: [String.t()]
  def scopes, do: @scopes

  @doc "The package names that the code of outputs still holds, by file."
  @spec known() :: %{String.t() => [String.t()]}
  def known, do: @known

  @doc """
  The findings for `files` (path and content): `{path, :new, name}` for a
  package name that `known` does not list, `{path, :gone, name}` for a
  listed one that the file no longer holds.

      iex> SdmapTools.Neutral.check([{"a.ex", ~s|# java.lang.A\\nx = "java.util.List"|}], %{})
      [{"a.ex", :new, "java.util.List"}]
      iex> SdmapTools.Neutral.check([{"a.ex", "x = 1"}], %{"a.ex" => ["java.util.List"]})
      [{"a.ex", :gone, "java.util.List"}]
  """
  @spec check([{String.t(), String.t()}], %{String.t() => [String.t()]}) ::
          [{String.t(), :new | :gone, String.t()}]
  def check(files, known) do
    found = Map.new(files, fn {path, content} -> {path, names(path, content)} end)

    for path <- Enum.sort(Map.keys(Map.merge(found, known))),
        {kind, names} <- [
          new: Map.get(found, path, []) -- Map.get(known, path, []),
          gone: Map.get(known, path, []) -- Map.get(found, path, [])
        ],
        name <- names,
        do: {path, kind, name}
  end

  @doc "The package names in the strings of a source file, sorted, each once."
  @spec names(String.t(), String.t()) :: [String.t()]
  def names(path, content) do
    path
    |> Path.extname()
    |> strings(content)
    |> Enum.flat_map(&Regex.scan(@package, &1))
    |> List.flatten()
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The strings and atoms of Elixir code, without its docs.
  defp strings(ext, content) when ext in [".ex", ".exs"] do
    {_, strings} =
      content
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {:@, _, [{doc, _, _}]}, acc when doc in [:moduledoc, :doc, :typedoc, :shortdoc] ->
          {nil, acc}

        text, acc when is_binary(text) ->
          {text, [text | acc]}

        atom, acc when is_atom(atom) ->
          {atom, [Atom.to_string(atom) | acc]}

        node, acc ->
          {node, acc}
      end)

    strings
  end

  # The quoted texts of JavaScript code outside its comments.
  defp strings(".js", content) do
    code = Regex.replace(~r{/\*.*?\*/|(?:^|\s)//.*?$}sm, content, "")
    for [_, _, text] <- Regex.scan(~r/(["'`])((?:\\.|(?!\1).)*)\1/s, code), do: text
  end

  defp strings(_ext, _content), do: []
end
