# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Catalog do
  @moduledoc """
  Checks the catalogs of constructs in `{libs,plugins}/*/priv/catalog/*.tsv`. Each
  entry needs a decision, and each one that the analyzers evaluate by now a
  test. `SdmapSdk.Catalog` describes the format. A test names the entries that
  it is for in a tag, by their area:

      @tag catalog: [{"typescript/syntax", ~w(ClassDeclaration HeritageClause)}]
  """

  @decisions ~w(evaluate none display type report)

  @typedoc "A line of a catalog: its number, and its area and name."
  @type entry :: {pos_integer(), {String.t(), String.t()}}

  @doc """
  What is wrong with a catalog, as a line number and a text, and the entries
  that need a test.

      iex> text = "# stage: 1\\na\\tx\\tk\\tevaluate\\t1\\tm\\t\\na\\ty\\tk\\t\\t\\t\\t\\na\\tz\\tk\\tevaluate\\t2\\tm\\t"
      iex> SdmapTools.Catalog.check(text)
      {[{3, "a y has no decision"}], [{2, {"a", "x"}}]}
  """
  @spec check(String.t()) :: {[{pos_integer(), String.t()}], [entry()]}
  def check(text) do
    case Regex.run(~r/^# stage: (\d+)$/m, text) do
      [_, stage] ->
        lines =
          for {line, n} <- text |> String.split("\n") |> Enum.with_index(1),
              line != "" and not String.starts_with?(line, "#"),
              do: {n, String.split(line, "\t")}

        problems = Enum.flat_map(lines, &problem/1) ++ order(lines)
        {Enum.sort(problems), tested(lines, String.to_integer(stage))}

      nil ->
        {[{1, "the line `# stage: N` is missing"}], []}
    end
  end

  defp problem({n, [area, name, kind, decision, stage, meaning, _note]}) do
    for {false, what} <- [
          {area != "" and name != "" and kind != "", "has no area, name or kind"},
          {decision != "", "has no decision"},
          {decision in ["" | @decisions], "has the unknown decision #{decision}"},
          {decision == "" or stage =~ ~r/^[1-9]$/, "has no stage"},
          {decision == "" or meaning != "", "has no meaning"}
        ],
        do: {n, "#{area} #{name} #{what}"}
  end

  defp problem({n, columns}), do: [{n, "has #{length(columns)} columns instead of 7"}]

  # Sorted, so that a change of the catalog shows only what changed.
  defp order(lines) do
    for [{_, [area, name | _]}, {n, [next_area, next | _]}] <- Enum.chunk_every(lines, 2, 1),
        {area, name} >= {next_area, next},
        do: {n, "#{next_area} #{next} is there twice or not in its place"}
  end

  defp tested(lines, stage) do
    for {n, [area, name, _, "evaluate", at, _, _]} <- lines,
        at =~ ~r/^\d+$/ and String.to_integer(at) <= stage,
        do: {n, {area, name}}
  end

  @doc """
  The entries that the tests of a file name.

      iex> SdmapTools.Catalog.named("@tag catalog: [{\\"a\\", [\\"x y\\"]}, {\\"b\\", ~w(z)}]")
      [{"a", "x y"}, {"b", "z"}]
  """
  @spec named(String.t()) :: [{String.t(), String.t()}]
  def named(code) do
    {_, found} =
      code
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {:tag, _, [[{:catalog, areas}]]} = node, found -> {node, [areas | found]}
        node, found -> {node, found}
      end)

    for areas <- Enum.reverse(found),
        {area, names} <- areas,
        name <- names(names),
        do: {area, name}
  end

  defp names({:sigil_w, _, [{:<<>>, _, [text]}, []]}), do: String.split(text)
  defp names(names) when is_list(names), do: names

  @doc "What is wrong with the catalogs of the repository at `root`, each with its place."
  @spec problems(Path.t()) :: [String.t()]
  def problems(root) do
    tests =
      for pattern <- ["*/test/**/*_test.exs", "{libs,plugins}/*/test/**/*_test.exs"],
          path <- files(root, pattern),
          do: read_tests(root, path)

    named = MapSet.new(Enum.concat(tests))

    checked =
      for path <- files(root, "{libs,plugins}/*/priv/catalog/*.tsv"),
          do: {path, root |> Path.join(path) |> File.read!()}

    found =
      for {path, text} <- checked, {problems, needed} = check(text) do
        untested = for {n, {area, name} = e} <- needed, e not in named, do: {n, area, name}

        for({n, text} <- problems, do: "#{path}:#{n}: #{text}") ++
          for {n, area, name} <- untested, do: "#{path}:#{n}: #{area} #{name} has no test"
      end

    known = for {_, text} <- checked, entry <- entries(text), into: MapSet.new(), do: entry

    unknown =
      for {area, name} <- Enum.sort(MapSet.difference(named, known)),
          do: "a test names #{area} #{name}, which no catalog has"

    Enum.concat(found) ++ unknown
  end

  defp files(root, pattern),
    do: root |> Path.join(pattern) |> Path.wildcard() |> Enum.map(&Path.relative_to(&1, root))

  # Most tests name no entry.
  defp read_tests(root, path) do
    code = root |> Path.join(path) |> File.read!()
    if code =~ "@tag catalog:", do: named(code), else: []
  end

  defp entries(text) do
    for line <- String.split(text, "\n"), [area, name | _] <- [String.split(line, "\t")] do
      {area, name}
    end
  end
end
