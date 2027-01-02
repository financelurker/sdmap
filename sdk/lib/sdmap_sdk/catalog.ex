# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Catalog do
  @moduledoc """
  A catalog of constructs: everything that code of a language or technology
  can hold, and what SDMap does with each. It is a text file with one entry
  in each line, its columns parted by tabs:

  1. `area`: where the name is from, such as a package
  2. `name`
  3. `kind`, such as `method`
  4. `decision`: `evaluate` (from its stage on, the map shows it), `none` (it
     has no effect that the map would show), `display` (only how something
     looks), `type` (nothing of it is left when the code runs) or `report`
     (left out on purpose, and the map says so)
  5. `stage`: the one that evaluates it
  6. `meaning` for the map
  7. `note`, may be empty

  Lines that begin with `#` are comments. `# stage: 2` is the stage that the
  analyzers have reached.

  An analyzer counts what it comes across, and the catalog says what of it
  the map leaves out.
  """

  alias SdmapSdk.Ui

  @typedoc "An entry. `open` is true if the analyzers do not evaluate it, or not yet."
  @type entry :: %{area: String.t(), name: String.t(), meaning: String.t(), open: boolean()}

  @typedoc "How often a construct occurs, and its first place."
  @type found :: {pos_integer(), path :: String.t(), line :: pos_integer() | nil}

  @doc """
  Reads the text of a catalog.

      iex> text = "# stage: 1\\nlang\\tclass\\tnode\\tevaluate\\t1\\tA class\\t\\nlang\\tif\\tnode\\tevaluate\\t2\\tBranch\\t"
      iex> for e <- SdmapSdk.Catalog.parse(text), do: {e.name, e.open}
      [{"class", false}, {"if", true}]
  """
  @spec parse(String.t()) :: [entry()]
  def parse(text) do
    [_, stage] = Regex.run(~r/^# stage: (\d+)$/m, text)
    stage = String.to_integer(stage)

    for <<first, _::binary>> = line <- String.split(text, "\n"), first != ?# do
      [area, name, _kind, decision, at, meaning | _] = String.split(line, "\t")
      open = decision == "report" or (decision == "evaluate" and String.to_integer(at) > stage)
      %{area: area, name: name, meaning: meaning, open: open}
    end
  end

  @doc """
  The entries of the attribute `diagnostics` for what the map leaves out of
  the code: one for each construct, with how often it occurs and its first
  place.

      iex> [diagnostic] = SdmapSdk.Catalog.diagnostics([{"if", "Branch", {3, "a.ts", 7}}], "js_code")
      iex> diagnostic["detail"]
      "if: Branch (3 times, first here)"
  """
  @spec diagnostics([{String.t(), String.t(), found()}], String.t()) :: [map()]
  def diagnostics(found, analyzer) do
    for {name, meaning, {count, path, line}} <- found do
      times = if count == 1, do: "once, here", else: "#{count} times, first here"
      detail = "#{name}: #{meaning} (#{times})"
      Ui.diagnostic("not_evaluated", analyzer, path: path, line: line, detail: detail)
    end
  end
end
