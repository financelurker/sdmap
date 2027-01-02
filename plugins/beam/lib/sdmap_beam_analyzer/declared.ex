# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Declared do
  @moduledoc """
  What the source code of a release says about its modules, from the sources
  of type `source_code` in the snapshot.

  A release keeps neither the names of parameters nor types and
  descriptions. Its source code adds them to the elements of the release; it
  never adds an element, a call or a step. A module of the release and one
  of the source code are the same if they have the same name; if several
  files define it, the one counts whose path ends in the path that the
  release records.

  SDMap takes for granted that the source code is that of the release.
  Where the two differ, a warning says how many functions do, and names the
  first (`SdmapSource.compare/3`).
  """

  alias SdmapBeam.{Module, Source}
  alias SdmapBeamAnalyzer.Sources
  alias SdmapSdk.{Analyzer.Input, Diagnostic}

  @typedoc "The modules of the source code by name, each with its source and file."
  @type index :: %{String.t() => [{String.t(), String.t(), Source.unit()}]}

  @typedoc "A difference between release and source code: the module and the function."
  @type deviation :: {String.t(), SdmapSource.deviation()}

  @doc "Reads the source code in the input; `nil` if it has none."
  @spec read(Input.t()) :: {index() | nil, [Diagnostic.t()]}
  def read(input) do
    case for source <- input.sources, source.type == "source_code", do: source do
      [] ->
        {nil, []}

      sources ->
        results =
          for(
            source <- sources,
            item <- source.items,
            Path.extname(item.key) in [".ex", ".erl"],
            do: {source.id, item.key}
          )
          |> Enum.sort()
          |> SdmapSdk.Parallel.stream(&file(&1, input.read))
          |> Enum.to_list()

        index =
          for({found, _} <- results, module <- found, do: module)
          |> Enum.group_by(fn {_source, _path, unit} -> unit.name end)

        {index, for({_, warnings} <- results, warning <- warnings, do: warning)}
    end
  end

  defp file({source, path}, read) do
    with {:ok, content} <- read.(source, path),
         {:ok, units, unread} <- Source.read(path, content) do
      warnings =
        for line <- Enum.take(unread, 1) do
          message = "#{length(unread)} declarations cannot be read, the first at line #{line}"
          warning(:unreadable_declaration, message, source, path)
        end

      {for(unit <- units, do: {source, path, unit}), warnings}
    else
      {:error, %Diagnostic{} = diagnostic} ->
        {[], [diagnostic]}

      {:error, reason} ->
        {[], [warning(:unreadable_source_code, reason(reason), source, path)]}
    end
  end

  defp reason(:encoding), do: "the file is not in UTF-8"
  defp reason({:syntax, nil}), do: "the file cannot be parsed"
  defp reason({:syntax, line}), do: "the file cannot be parsed from line #{line} on"

  defp warning(code, message, source, path),
    do: Diagnostic.warning(code, message, %{"source" => source, "item" => path})

  @doc "The source code of each of the modules (with its application) that has one."
  @spec units(index() | nil, [{String.t(), Module.t()}]) :: %{String.t() => Source.unit()}
  def units(nil, _modules), do: %{}

  def units(index, modules) do
    for {app, module} <- modules,
        unit = unit(Map.get(index, module.name, []), Sources.in_project(module.source_file, app)),
        into: %{},
        do: {module.name, unit}
  end

  defp unit([], _file), do: nil
  defp unit([{_source, _path, unit}], _file), do: unit
  defp unit(_several, nil), do: nil

  defp unit(several, file) do
    case for {_, path, unit} <- several,
             path == file or String.ends_with?(path, "/" <> file),
             do: unit do
      [unit] -> unit
      _ -> nil
    end
  end

  @doc """
  Gives the names of the parameters of a function as the module's code knows
  it, by its name there, arity and line (the option `names` of
  `SdmapBeam.Code.read/3`).
  """
  @spec names(Source.unit() | nil) ::
          (String.t(), non_neg_integer(), pos_integer() | nil -> [String.t() | nil])
  def names(nil), do: fn _name, _arity, _line -> [] end

  def names(unit) do
    codes = Enum.group_by(unit.functions, &{&1.kind, &1.name, &1.arity})

    fn
      # A macro gets its caller before its own parameters.
      "MACRO-" <> name, arity, line -> [nil | names(codes[{:macro, name, arity - 1}], line)]
      name, arity, line -> names(codes[{:function, written(name), arity}], line)
    end
  end

  defp names(nil, _line), do: []
  defp names(codes, line), do: SdmapSource.at_line(codes, line).names

  @doc """
  The name of a function in the source code. Where a module replaces a
  function that it has declared with `defoverridable`, as a component of
  Phoenix does, the one of the source code is compiled under another name.

      iex> SdmapBeamAnalyzer.Declared.written("flash (overridable 1)")
      "flash"
  """
  @spec written(String.t()) :: String.t()
  def written(name), do: String.replace(name, ~r/ \(overridable \d+\)\z/, "")

  @doc "What the source code adds to a function, as attributes of its element."
  @spec attributes(SdmapSource.code() | nil) :: map()
  def attributes(nil), do: %{}

  def attributes(code) do
    %{
      "parameter_names" => Enum.map(code.names, &(&1 || "_")),
      "parameters" => code.parameters,
      "returns" => code.returns,
      "documentation" => code.documentation,
      "deprecated" => code.deprecated
    }
  end

  @changes [
    moved: {:source_code_moved, "are at another line in the source code than in the release"},
    not_in_source: {:not_in_source_code, "of the release are not in its source code"},
    not_in_artifact: {:not_in_release, "of the source code are not in the release"}
  ]

  @doc "The warnings about the differences between the release and its source code."
  @spec warnings([deviation()], String.t()) :: [Diagnostic.t()]
  def warnings(deviations, source) do
    by_change = Enum.group_by(deviations, fn {_module, d} -> d.change end)

    for {change, {code, text}} <- @changes, [{module, first} | _] = all <- [by_change[change]] do
      message =
        "#{length(all)} functions #{text}, the first is #{module}##{first.name}/#{first.arity}" <>
          lines(first) <> ": is the source code that of this release?"

      Diagnostic.warning(code, message, %{"source" => source})
    end
  end

  defp lines(%{source_line: nil, artifact_line: line}), do: " (line #{line} in the release)"
  defp lines(%{source_line: line, artifact_line: nil}), do: " (line #{line} in the source code)"

  defp lines(%{source_line: source, artifact_line: artifact}),
    do: " (line #{source} in the source code, #{artifact} in the release)"
end
