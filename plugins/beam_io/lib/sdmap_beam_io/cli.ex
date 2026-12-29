# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamIo.Cli do
  @moduledoc """
  The commands of the programs of an OTP release (technology `cli`) and
  their options (technology `argument`).

  A program starts at a public `main/1` of an application of the release
  that is not part of Erlang/OTP or Elixir, the convention of escripts.
  Its argument is the list of words of the command line;
  `SdmapBeam.Words` follows it, and the values that carry its words,
  through that function and the functions of the same application they
  are passed to (see there for the limits), and finds the words the code
  compares with constant texts and where the code dispatches each
  command.

  A command is the list of words that no other command extends: the
  program's name and its words are the address of an `operation` of the
  technology `cli` with the release's name as its namespace. The
  function the command runs from `exposes` it, with `calls`: for each
  function the walk followed from there on the command's paths, the ids
  of the functions it calls on them (sorted), the branch of each that
  serves the command. A walk that stopped early gives no `calls`. Where
  the walk finds no place that dispatches the command, each function
  that compares its last word exposes it, without `calls`. Its
  options are those parsed from the words it is found in, and from those
  after it; each is a `config_source` of the technology `argument` (its
  name without dashes), which the function that parses it `requires`.
  Links have `heuristic: true`.
  """

  alias SdmapBeam.{Atoms, Chunks, Code, Words}
  alias SdmapSdk.{Diagnostic, Element, Link}
  alias SdmapSpec.Contract

  @doc "Whether an element is a function that may start a program."
  @spec entry?(Element.t()) :: boolean()
  def entry?(%Element{type: "function", attributes: %{"name" => "main", "arity" => 1} = a}),
    do: a["kind"] == "function" and "public" in Map.get(a, "access", [])

  def entry?(_element), do: false

  @doc """
  The commands of the programs of `artifact`, with the elements and links
  they give. `elements` are those of the map; `read` reads an item of the
  artifact's source.
  """
  @spec contribution(Element.t(), [Element.t()], map(), (String.t(), String.t() -> term())) ::
          %{elements: [Element.t()], links: [Link.t()], diagnostics: [Diagnostic.t()]}
  def contribution(artifact, elements, by_id, read) do
    program = artifact.attributes["release"]

    results =
      for entry <- elements,
          entry.source == artifact.source and entry?(entry),
          library = library(entry, by_id),
          library != nil and library.attributes["otp"] != true,
          program != nil do
        modules = modules(library, elements, by_id)
        {entry, walk(entry, modules, read, artifact.source, by_id)}
      end

    results = for {entry, walked} <- results, walked != nil, do: {entry, walked}
    contribution = found(artifact, program, Enum.map(results, &elem(&1, 1)), elements)

    diagnostics =
      for {entry, %{truncated: true}} <- results do
        Diagnostic.warning(
          :limit_exceeded,
          "the program has too many ways to follow them all, so commands may be missing",
          %{"source" => artifact.source, "element" => entry.id}
        )
      end

    Map.put(contribution, :diagnostics, diagnostics)
  end

  defp library(function, by_id) do
    with %Element{type: "unit"} = unit <- by_id[function.parent],
         %Element{type: "namespace"} = namespace <- by_id[unit.parent],
         %Element{type: "library"} = library <- by_id[namespace.parent],
         do: library,
         else: (_ -> nil)
  end

  # The BEAM files of the modules of a library, by the module's atom.
  defp modules(library, elements, by_id) do
    for %Element{type: "unit"} = unit <- elements,
        %Element{type: "namespace"} = ns <- [by_id[unit.parent]],
        ns.parent == library.id,
        into: %{},
        do: {atom_name(unit), "#{library.attributes["path"]}/ebin/#{atom_name(unit)}.beam"}
  end

  @doc false
  @spec atom_name(Element.t()) :: String.t()
  def atom_name(%Element{key: key, layers: layers}) do
    cond do
      "elixir" in layers -> "Elixir." <> key
      String.starts_with?(key, ":") -> String.trim_leading(key, ":")
      true -> key
    end
  end

  ## Walking

  defp walk(entry, modules, read, source, by_id) do
    unit = by_id[entry.parent]
    program = load(modules, atom_name(unit), read, source)
    load = fn module -> load(modules, module, read, source) end
    program && Words.walk(program, {"main", 1}, [Words.argv()], load)
  end

  # The code of a module of the library; nil for any other module or one
  # that cannot be read.
  defp load(modules, module, read, source) do
    with {:ok, item} <- Map.fetch(modules, module),
         {:ok, binary} <- read.(source, item),
         {:ok, chunks} <- Chunks.read(binary),
         {:ok, atoms} <- Atoms.read(chunks),
         {:ok, program} <- Code.program(chunks, atoms) do
      program
    else
      _ -> nil
    end
  end

  ## Elements and links

  defp found(artifact, program, results, elements) do
    namespace = Contract.namespace(program)
    functions = for %Element{type: "function"} = f <- elements, into: %{}, do: {f.key, f.id}
    id = fn {module, {name, arity}} -> functions["#{module_name(module)}##{name}/#{arity}"] end
    commands = Enum.flat_map(results, & &1.commands)
    parsers = Enum.flat_map(results, & &1.parsers)
    runs = results |> Enum.flat_map(& &1.runs) |> Enum.group_by(& &1.words)
    branches? = not Enum.any?(results, & &1.truncated)
    all = commands |> Enum.map(& &1.words) |> MapSet.new()

    leaves =
      commands
      |> Enum.reject(fn c -> Enum.any?(all, &extends?(&1, c.words)) end)
      |> Enum.group_by(& &1.words)
      |> Enum.sort()

    parsed = Enum.group_by(parsers, & &1.words, & &1.options)

    operations =
      for {words, found} <- leaves do
        options =
          (Enum.flat_map(found, & &1.options) ++ List.flatten(Map.get(parsed, words, [])))
          |> Enum.uniq()
          |> Enum.sort()

        {operation(artifact, namespace, program, words, options),
         exposing(Map.get(runs, words, []), found, id, branches?)}
      end

    arguments =
      for p <- parsers,
          option <- p.options,
          function = id.(p.at),
          function != nil,
          uniq: true,
          do: {String.trim_leading(option, "-"), function}

    sources =
      arguments
      |> Enum.map(&elem(&1, 0))
      |> Enum.uniq()
      |> Enum.sort()
      |> Map.new(&{&1, argument(artifact, namespace, &1)})

    %{
      elements: Enum.map(operations, &elem(&1, 0)) ++ Map.values(sources),
      links:
        for(
          {operation, functions} <- operations,
          {f, calls} <- functions,
          do: Link.new("exposes", f, operation.id, exposes(calls))
        ) ++
          for(
            {name, f} <- Enum.sort(arguments),
            do: Link.new("requires", f, sources[name].id, %{"heuristic" => true})
          )
    }
  end

  # The functions that expose a command, each with the calls of each
  # function on the command's paths (nil when the walk stopped early):
  # the one it runs from, or else each that compares its last word.
  defp exposing(runs, found, id, branches?) do
    with [run | _] <- runs, function when function != nil <- id.(run.at) do
      calls =
        for {f, called} <- run.calls,
            f = id.(f),
            f != nil,
            into: %{},
            do:
              {f, called |> Enum.map(id) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.sort()}

      [{function, if(branches?, do: Map.put_new(calls, function, []))}]
    else
      _ ->
        found
        |> Enum.map(&{id.(&1.at), nil})
        |> Enum.reject(&is_nil(elem(&1, 0)))
        |> Enum.uniq()
        |> Enum.sort()
    end
  end

  defp exposes(nil), do: %{"heuristic" => true}
  defp exposes(calls), do: %{"heuristic" => true, "calls" => calls}

  defp extends?(longer, words),
    do: length(longer) > length(words) and List.starts_with?(longer, words)

  defp module_name("Elixir." <> name), do: name

  defp module_name(name) do
    if String.match?(name, ~r/^[A-Z]/), do: ":" <> name, else: name
  end

  defp operation(artifact, namespace, program, words, options) do
    address = Enum.join([program | words], " ")

    Element.new("operation", artifact.source, Contract.key("cli", namespace, address),
      name: address,
      parent: artifact.id,
      layers: ["cli"],
      attributes: %{
        "contract" => Contract.attribute("call", "cli", namespace, address),
        "shown_in" => "CLI",
        "cli" => %{"program" => program, "command" => words, "options" => options}
      }
    )
  end

  defp argument(artifact, namespace, name) do
    Element.new("config_source", artifact.source, Contract.key("argument", namespace, name),
      name: name,
      parent: artifact.id,
      layers: ["config"],
      attributes: %{
        "contract" => Contract.attribute("configuration", "argument", namespace, name),
        "argument" => %{"name" => name}
      }
    )
  end
end
