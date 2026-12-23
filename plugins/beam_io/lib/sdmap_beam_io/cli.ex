# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamIo.Cli do
  @moduledoc """
  The commands of the programs of an OTP release (technology `cli`) and
  their options (technology `argument`).

  A program starts at a public `main/1` of an application of the release
  that is not part of Erlang/OTP or Elixir, the convention of escripts.
  Its argument is the list of words of the command line;
  `SdmapBeam.Words` follows it through that function and the functions of
  the same application it is passed to, up to #{8} calls deep and #{500}
  functions, and finds the words the code compares with constant texts.
  A value the code computes by calling a function with constant
  arguments, such as the options for `OptionParser.parse/2`, is the
  constant that function returns, up to #{3} calls deep.

  A command is the list of words that no other command extends: the
  program's name and its words are the address of an `operation` of the
  technology `cli` with the release's name as its namespace, which each
  function that compares its last word `exposes`. Its options are those
  parsed from the words it is found in, and from those after it; each is
  a `config_source` of the technology `argument` (its name without
  dashes), which the function that parses it `requires`. Links have
  `heuristic: true`.
  """

  alias SdmapBeam.{Atoms, Chunks, Code, Words}
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  @max_depth 8
  @max_walks 500
  @max_evaluate 3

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
          %{elements: [Element.t()], links: [Link.t()]}
  def contribution(artifact, elements, by_id, read) do
    program = artifact.attributes["release"]

    results =
      for entry <- elements,
          entry.source == artifact.source and entry?(entry),
          library = library(entry, by_id),
          library != nil and library.attributes["otp"] != true,
          program != nil do
        modules = modules(library, elements, by_id)
        walk(entry, modules, read, artifact.source, by_id)
      end

    found(artifact, program, results, elements)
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
    loader = fn module -> load(modules, module, read, source) end
    start = {atom_name(unit), {"main", 1}, [Words.argv()], 0}
    go([start], %{}, %{}, loader, %{commands: [], parsers: [], walks: 0})
  end

  defp go([], _seen, _programs, _loader, acc), do: acc

  defp go([{module, function, args, depth} = item | queue], seen, programs, loader, acc) do
    if Map.has_key?(seen, item) or depth > @max_depth or acc.walks >= @max_walks do
      go(queue, seen, programs, loader, acc)
    else
      programs = Map.put_new_lazy(programs, module, fn -> loader.(module) end)
      evaluate = evaluate(module, programs, loader, 0)
      result = programs[module] && Words.walk(programs[module], function, args, evaluate)
      {next, acc} = walked(result, item, acc)
      go(queue ++ next, Map.put(seen, item, true), programs, loader, acc)
    end
  end

  # What one walk adds: its commands and parsers, and the calls to follow.
  defp walked(nil, _item, acc), do: {[], acc}

  defp walked(result, {module, function, _args, depth}, acc) do
    at = {module, function}

    acc = %{
      acc
      | commands: acc.commands ++ Enum.map(result.commands, &Map.put(&1, :at, at)),
        parsers: acc.parsers ++ Enum.map(result.parsers, &Map.put(&1, :at, at)),
        walks: acc.walks + 1
    }

    next =
      for %{call: call, arguments: arguments} <- result.calls,
          {callee, fun} = target(call, module),
          do: {callee, fun, arguments, depth + 1}

    {next, acc}
  end

  defp target({:local, name, arity}, module), do: {module, {name, arity}}
  defp target({:remote, module, name, arity}, _module), do: {module, {name, arity}}

  # The constant that a call with constant arguments returns: the one
  # value that every path of the function returns.
  defp evaluate(module, programs, loader, depth) do
    fn call, args -> evaluate(target(call, module), args, programs, loader, depth) end
  end

  defp evaluate({callee, function}, args, programs, loader, depth) do
    with true <- depth < @max_evaluate,
         %{} = program <- Map.get_lazy(programs, callee, fn -> loader.(callee) end),
         evaluate = evaluate(callee, programs, loader, depth + 1),
         %{returns: [value], truncated: false} <-
           Words.walk(program, function, Enum.map(args, &Words.constant/1), evaluate) do
      Words.constant_of(value)
    else
      _ -> :error
    end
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

  defp found(_artifact, _program, [], _elements), do: %{elements: [], links: []}

  defp found(artifact, program, results, elements) do
    namespace = Contract.namespace(program)
    functions = for %Element{type: "function"} = f <- elements, into: %{}, do: {f.key, f.id}
    id = fn {module, {name, arity}} -> functions["#{module_name(module)}##{name}/#{arity}"] end

    commands = Enum.flat_map(results, & &1.commands)
    parsers = Enum.flat_map(results, & &1.parsers)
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
         found |> Enum.map(&id.(&1.at)) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.sort()}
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
          f <- functions,
          do: Link.new("exposes", f, operation.id, %{"heuristic" => true})
        ) ++
          for(
            {name, f} <- Enum.sort(arguments),
            do: Link.new("requires", f, sources[name].id, %{"heuristic" => true})
          )
    }
  end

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
        "cli" => %{"program" => program, "command" => words, "options" => options}
      }
    )
  end

  defp argument(artifact, namespace, name) do
    Element.new("config_source", artifact.source, Contract.key("argument", namespace, name),
      name: "argument " <> name,
      parent: artifact.id,
      layers: ["config"],
      attributes: %{
        "contract" => Contract.attribute("configuration", "argument", namespace, name),
        "argument" => %{"name" => name}
      }
    )
  end
end
