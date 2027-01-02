# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Code do
  @moduledoc """
  The functions of a BEAM file and the calls in their code, from its
  `Code` chunk, with the `ImpT` (imported functions), `FunT`
  (anonymous functions) and `Line` chunks.

  The `Code` chunk is a header and a stream of instructions, each an
  opcode byte and as many operands as the opcode has (see
  `SdmapBeam.Compact.operand/1`). A function begins with `func_info`;
  the labels that follow it belong to it. Calls name their target by a
  label (a local call), by an entry of `ImpT` (a call of another module,
  or a remote call of the same module) or by an entry of `FunT` (the
  creation of an anonymous function, whose code is a function of the
  module too). A call whose module is known only at run time
  (`module.fun(args)`, the instructions `apply` and `apply_last`) is
  listed by the name of the function, where an atom is moved into its
  register before it in the same block. Calls of a function value and of
  built-in functions are not listed.

  `SdmapBeam.Opcodes` has the instructions; a file that uses a later one
  is reported as `{:unknown_opcode, n}`. What a function does that the
  analysis does not read yet is counted in its `unread`.
  """

  alias SdmapBeam.{Compact, Lines, Literals, Opcodes}

  @label 1
  @func_info 2
  @int_code_end 3
  @calls [4, 5, 6]
  @calls_ext [7, 8, 78]
  @make_fun2 103
  @make_fun3 171
  @line 153
  @move 64
  @apply 112
  @apply_last 113
  # The most arguments a BEAM function can take.
  @max_arity 255

  @typedoc """
  A call: of a function of the same module by its name and arity
  (`:local`), of a function of a module by the module's atom, the name
  and the arity (`:remote`), or the creation of an anonymous function
  whose code is the function of the same module with that name and arity
  (`:fun`), or of the function with that name and arity of a module known
  only at run time (`:dynamic`).
  """
  @type call ::
          {:local, String.t(), non_neg_integer()}
          | {:remote, String.t(), String.t(), non_neg_integer()}
          | {:fun, String.t(), non_neg_integer()}
          | {:dynamic, String.t(), non_neg_integer()}

  @typedoc """
  A function: its name and arity as in the file, its first line (`nil`
  if the file records none), whether an Elixir macro wrote it
  (`generated?`, known where its first line is one of the macro's file),
  its calls in the order of the code, each as often as the code makes it,
  how often it does what the analysis does not read yet (`unread`), and
  its `control_flow` if asked for.
  """
  @type function_code :: %{
          optional(:control_flow) => map(),
          name: String.t(),
          arity: non_neg_integer(),
          line: pos_integer() | nil,
          generated?: boolean(),
          calls: [call()],
          unread: %{Opcodes.construct() => pos_integer()}
        }

  @typedoc "Why the code of a module cannot be read."
  @type reason :: :malformed | {:missing_chunk, String.t()} | {:unknown_opcode, pos_integer()}

  @doc """
  The functions of a module in the order of its code. Needs the atom table
  (`SdmapBeam.Atoms.read/1`) to name them.

  With the option `control_flow: :elixir` or `:erlang` (the language of
  the module), each function also has its `control_flow`
  (`SdmapBeam.ControlFlow.build/2`); with `only`, a list of names and
  arities, only those functions. With `texts: true` as well, its data
  flow holds the texts the code works with, for an analyzer that needs
  them, such as the path of a file; such a control flow must not go into
  the map (see `SdmapBeam.ControlFlow`). `replace` gives texts of the
  literals that the control flow has others for
  (`SdmapBeam.Literals.replace/2`), and `names` the names of parameters
  that conditions have instead of `arg1`: a function that gets the name,
  arity and first line of a function of the file and returns a list, with
  `nil` for a parameter without one.
  """
  @spec read(%{String.t() => binary()}, SdmapBeam.Atoms.t(), keyword()) ::
          {:ok, [function_code()]} | {:error, reason()}
  def read(chunks, atoms, opts \\ [])

  def read(%{"Code" => code} = chunks, atoms, opts) do
    atoms = List.to_tuple(atoms)
    language = Keyword.get(opts, :control_flow)

    with {:ok, instructions} <- instructions(code, language != nil),
         {:ok, imports} <- imports(chunks, atoms),
         {:ok, funs} <- funs(chunks),
         {:ok, lines} <- Lines.items(chunks),
         {:ok, functions, labels} <- functions(instructions, atoms, lines),
         {:ok, functions} <- resolve(functions, labels, imports, funs, atoms) do
      lines = lines |> Enum.map(&elem(&1, 0)) |> List.to_tuple()
      tables = %{atoms: atoms, imports: imports, funs: funs, labels: labels, lines: lines}
      tables = if Keyword.get(opts, :texts), do: texts(tables, chunks), else: tables
      only = if list = Keyword.get(opts, :only), do: Map.new(list, &{&1, true})
      replace = Keyword.get(opts, :replace, %{})
      names = Keyword.get(opts, :names, fn _name, _arity, _line -> [] end)
      tables = Map.merge(tables, %{chunks: chunks, only: only, replace: replace, names: names})
      flows(functions, tables, language)
    end
  end

  def read(_chunks, _atoms, _opts), do: {:error, {:missing_chunk, "Code"}}

  @doc """
  The instructions of the function `name/arity` after its `func_info`,
  each as its opcode and operands (`SdmapBeam.Compact.operand/1`), or
  `nil` if the module has no such function.
  """
  @spec instructions(%{String.t() => binary()}, SdmapBeam.Atoms.t(), {String.t(), arity()}) ::
          {:ok, [{pos_integer(), [Compact.operand()]}] | nil} | {:error, reason()}
  def instructions(%{"Code" => code}, atoms, {name, arity}) do
    atoms = List.to_tuple(atoms)

    with {:ok, instructions} <- instructions(code, true) do
      instructions
      |> Enum.drop_while(fn
        {@func_info, [_module, {2, n}, {0, ^arity}]} -> atom(atoms, n) != {:ok, name}
        _instruction -> true
      end)
      |> case do
        [_func_info | rest] -> {:ok, Enum.take_while(rest, &(elem(&1, 0) != @func_info))}
        [] -> {:ok, nil}
      end
    end
  end

  def instructions(_chunks, _atoms, _function), do: {:error, {:missing_chunk, "Code"}}

  @typedoc """
  The code of a module as `program/2` reads it: the instructions of each
  function after its `func_info`, by name and arity, the function that
  each label belongs to, the imported functions as `{module, name,
  arity}`, the label of each fun (`FunT`, by its index), the atoms (the
  first is the module) and the literals, still encoded.
  """
  @type program :: %{
          functions: %{{String.t(), arity()} => [{pos_integer(), [Compact.operand()]}]},
          labels: %{non_neg_integer() => {String.t(), arity()} | nil},
          imports: tuple(),
          funs: tuple(),
          atoms: tuple(),
          literals: Literals.t()
        }

  @doc """
  The instructions of all functions of a BEAM file, with the tables
  needed to follow them (see `t:program/0`), for an analyzer that
  interprets them, such as `SdmapBeam.Words`.
  """
  @spec program(%{String.t() => binary()}, SdmapBeam.Atoms.t()) ::
          {:ok, program()} | {:error, reason()}
  def program(%{"Code" => code} = chunks, atoms) do
    atoms = List.to_tuple(atoms)

    with {:ok, instructions} <- instructions(code, true),
         {:ok, imports} <- imports(chunks, atoms),
         {:ok, funs} <- funs(chunks),
         {:ok, lines} <- Lines.items(chunks),
         {:ok, functions, labels} <- functions(instructions, atoms, lines) do
      {:ok,
       %{
         functions: Map.new(functions, &{{&1.name, &1.arity}, &1.code}),
         labels: labels,
         imports: imports,
         funs: funs,
         atoms: atoms,
         literals: literals(chunks)
       }}
    end
  end

  def program(_chunks, _atoms), do: {:error, {:missing_chunk, "Code"}}

  defp flows(functions, _tables, nil),
    do: {:ok, Enum.map(functions, &Map.drop(&1, [:code, :clause]))}

  defp flows(functions, tables, language) do
    {chunks, tables} = Map.pop(tables, :chunks)
    {only, tables} = Map.pop(tables, :only)
    {replace, tables} = Map.pop(tables, :replace)
    {names, tables} = Map.pop(tables, :names)
    literals = chunks |> literals() |> Literals.replace(replace)

    tables = Map.merge(tables, %{literals: literals, strings: Map.get(chunks, "StrT", "")})

    Enum.reduce_while(functions, {:ok, []}, fn
      f, {:ok, acc} when is_map(only) and not is_map_key(only, {f.name, f.arity}) ->
        {:cont, {:ok, [Map.drop(f, [:code, :clause]) | acc]}}

      f, {:ok, acc} ->
        ctx =
          Map.merge(tables, %{
            clause: f.clause,
            line: f.line,
            arity: f.arity,
            language: language,
            names: f.name |> names.(f.arity, f.line) |> List.to_tuple()
          })

        case SdmapBeam.ControlFlow.build(f.code, ctx) do
          {:ok, flow} ->
            f = f |> Map.drop([:code, :clause]) |> Map.put(:control_flow, flow)
            f = %{f | calls: Enum.reject(f.calls, &field?(&1, flow))}
            {:cont, {:ok, [f | acc]}}

          error ->
            {:halt, error}
        end
    end)
    |> case do
      {:ok, functions} -> {:ok, Enum.reverse(functions)}
      error -> error
    end
  end

  # Before Elixir 1.17, `x.field` is in the code as a call of `field/0` on
  # the module `x` too; the control flow tells it apart and has no such call.
  defp field?({:dynamic, _name, 0} = call, %{"truncated" => false, "nodes" => nodes}),
    do: not Enum.any?(nodes, &(&1["call"] == call))

  defp field?(_call, _flow), do: false

  # The string table, which the parts of binaries the code builds point
  # into.
  defp texts(tables, chunks), do: Map.put(tables, :texts, Map.get(chunks, "StrT", ""))

  # The literals of the file; none where they cannot be read, so that
  # constants in the data flow stay `…`.
  defp literals(chunks) do
    case Literals.read(chunks) do
      {:ok, literals} -> literals
      {:error, _} -> {}
    end
  end

  ## Instructions

  defp instructions(<<header_size::32, rest::binary>>, all?)
       when header_size <= byte_size(rest) do
    <<header::binary-size(^header_size), stream::binary>> = rest

    case header do
      <<0::32, max_opcode::32, _labels::32, _funs::32, _::binary>> ->
        if max_opcode == 0 or Opcodes.info(max_opcode),
          do: decode(stream, all?, [], %{}),
          else: {:error, {:unknown_opcode, max_opcode}}

      _ ->
        {:error, :malformed}
    end
  end

  defp instructions(_code, _all?), do: {:error, :malformed}

  defp decode(<<>>, _all?, acc, _atoms), do: {:ok, Enum.reverse(acc)}
  defp decode(<<@int_code_end, _::binary>>, _all?, acc, _atoms), do: {:ok, Enum.reverse(acc)}

  defp decode(<<opcode, rest::binary>>, all?, acc, atoms) do
    with {_name, arity, _class} <- Opcodes.info(opcode),
         {:ok, operands, rest} <- operands(arity, rest, []) do
      operands = if opcode in [@apply, @apply_last], do: named(operands, atoms), else: operands
      acc = if all?, do: [{opcode, operands} | acc], else: keep(opcode, operands, acc)
      decode(rest, all?, acc, moved(opcode, operands, atoms))
    else
      nil -> {:error, {:unknown_opcode, opcode}}
      error -> error
    end
  end

  # The atoms moved into x registers since the last label or call, which
  # an `apply` takes the name of its function from. An instruction that
  # names a register in any other way forgets what it held.
  defp moved(@move, [{2, atom}, {3, x}], atoms) when atom > 0, do: Map.put(atoms, x, atom)

  defp moved(opcode, _operands, _atoms)
       when opcode in [@label, @apply, @apply_last] or opcode in @calls or opcode in @calls_ext,
       do: %{}

  defp moved(_opcode, operands, atoms) do
    Enum.reduce(operands, atoms, fn
      {3, x}, acc -> Map.delete(acc, x)
      {:typed, {3, x}, _type}, acc -> Map.delete(acc, x)
      {:list, list}, acc -> moved(0, list, acc)
      _operand, acc -> acc
    end)
  end

  # The operands of an `apply` with `{:function, atom}` added: the index
  # of the atom that names its function, or nil.
  defp named([{0, arity} | _] = operands, atoms),
    do: operands ++ [{:function, Map.get(atoms, arity + 1)}]

  defp named(operands, _atoms), do: operands

  defp operands(0, rest, acc), do: {:ok, Enum.reverse(acc), rest}

  defp operands(n, rest, acc) do
    with {:ok, operand, rest} <- Compact.operand(rest), do: operands(n - 1, rest, [operand | acc])
  end

  # Without the control flow, only the instructions that name functions,
  # labels and lines are kept, and those the analysis does not read.
  defp keep(opcode, operands, acc)
       when opcode in [@label, @func_info, @make_fun2, @make_fun3, @line, @apply, @apply_last] or
              opcode in @calls or opcode in @calls_ext,
       do: [{opcode, operands} | acc]

  defp keep(opcode, operands, acc),
    do: if(unread(opcode), do: [{opcode, operands} | acc], else: acc)

  # What an instruction does that the analysis does not read, or nil.
  defp unread(opcode) do
    case Opcodes.info(opcode) do
      {_name, _arity, class} when class in [:read, :no_effect] -> nil
      {_name, _arity, construct} -> construct
    end
  end

  ## Functions

  # Splits the instructions into functions: {name, arity, line, calls},
  # with the calls still naming labels, imports and anonymous functions,
  # and a map from each label to the function it belongs to.
  defp functions(instructions, atoms, lines) do
    lines = List.to_tuple(lines)
    initial = %{current: nil, line: nil, label: nil, functions: [], labels: %{}}

    instructions
    |> Enum.reduce_while({:ok, initial}, fn instruction, {:ok, state} ->
      case step(instruction, state, atoms, lines) do
        {:ok, state} -> {:cont, {:ok, record(instruction, state)}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, state} -> {:ok, Enum.reverse(finish(state).functions), state.labels}
      error -> error
    end
  end

  defp step({@line, [{0, index}]}, state, _atoms, lines) do
    cond do
      index == 0 -> {:ok, %{state | line: nil}}
      index <= tuple_size(lines) -> {:ok, %{state | line: elem(lines, index - 1)}}
      true -> {:error, :malformed}
    end
  end

  defp step({@func_info, [{2, _module}, {2, name}, {0, arity}]}, state, atoms, _lines)
       when arity <= @max_arity do
    with {:ok, name} <- atom(atoms, name) do
      # The line that a line item gives to a whole function, and to a step,
      # which has none in the file of a macro (`Lines.items/1`).
      {step, line} = state.line || {0, 0}
      state = finish(state)

      current = %{
        name: name,
        arity: arity,
        line: if(line > 0, do: line),
        generated?: line > 0 and step == 0,
        calls: [],
        unread: %{},
        code: [],
        clause: state.label
      }

      {:ok, %{state | current: current}}
    end
  end

  defp step({@label, [{0, label}]}, %{current: nil} = state, _atoms, _lines),
    do: {:ok, %{state | label: label, labels: Map.put(state.labels, label, nil)}}

  defp step({@label, [{0, label}]}, state, _atoms, _lines) do
    %{name: name, arity: arity} = state.current
    {:ok, %{state | label: label, labels: Map.put(state.labels, label, {name, arity})}}
  end

  defp step({_opcode, _operands}, %{current: nil}, _atoms, _lines), do: {:error, :malformed}

  defp step({opcode, [_arity, {5, label} | _]}, state, _atoms, _lines) when opcode in @calls,
    do: {:ok, add(state, {:label, label})}

  defp step({opcode, [_arity, {0, import} | _]}, state, _atoms, _lines)
       when opcode in @calls_ext,
       do: {:ok, add(state, {:import, import})}

  defp step({@make_fun2, [{0, fun}]}, state, _atoms, _lines), do: {:ok, add(state, {:fun, fun})}

  defp step({op, [{0, arity} | operands]}, state, _atoms, _lines)
       when op in [@apply, @apply_last] do
    case List.last(operands) do
      {:function, atom} when is_integer(atom) -> {:ok, add(state, {:dynamic, atom, arity})}
      _ -> {:ok, state}
    end
  end

  defp step({@make_fun3, [{0, fun} | _]}, state, _atoms, _lines),
    do: {:ok, add(state, {:fun, fun})}

  # The other instructions are only kept for the control flow.
  defp step({opcode, _operands}, state, _atoms, _lines)
       when opcode not in [@label, @func_info, @make_fun2, @make_fun3, @line, @apply, @apply_last] and
              opcode not in @calls and opcode not in @calls_ext do
    case unread(opcode) do
      nil ->
        {:ok, state}

      construct ->
        {:ok, update_in(state.current.unread, &Map.update(&1, construct, 1, fn n -> n + 1 end))}
    end
  end

  defp step(_instruction, _state, _atoms, _lines), do: {:error, :malformed}

  defp add(state, call), do: update_in(state.current.calls, &[call | &1])

  # The instructions of the current function after its `func_info`.
  defp record({@func_info, _}, state), do: state
  defp record(_instruction, %{current: nil} = state), do: state
  defp record(instruction, state), do: update_in(state.current.code, &[instruction | &1])

  defp finish(%{current: nil} = state), do: state

  # The label and line before the next function's `func_info` are not
  # part of the function.
  defp finish(state) do
    code = Enum.drop_while(state.current.code, fn {op, _} -> op in [@label, @line] end)

    function = %{
      state.current
      | calls: Enum.reverse(state.current.calls),
        code: Enum.reverse(code)
    }

    %{state | current: nil, functions: [function | state.functions]}
  end

  defp resolve(functions, labels, imports, funs, atoms) do
    result =
      Enum.reduce_while(functions, [], fn function, acc ->
        case resolve_calls(function.calls, labels, imports, funs, atoms) do
          {:ok, calls} -> {:cont, [%{function | calls: calls} | acc]}
          :error -> {:halt, :error}
        end
      end)

    if result == :error, do: {:error, :malformed}, else: {:ok, Enum.reverse(result)}
  end

  defp resolve_calls(calls, labels, imports, funs, atoms) do
    resolved =
      for call <- calls do
        case call do
          {:dynamic, atom, arity} -> dynamic(atoms, atom, arity)
          {:label, label} -> local(labels, label, :local)
          {:import, i} when i < tuple_size(imports) -> {:remote, elem(imports, i)}
          {:fun, i} when i < tuple_size(funs) -> local(labels, elem(funs, i), :fun)
          _ -> :error
        end
      end

    if :error in resolved,
      do: :error,
      else: {:ok, Enum.map(resolved, &flatten/1)}
  end

  defp local(labels, label, kind) do
    case Map.get(labels, label) do
      {name, arity} -> {kind, {name, arity}}
      _ -> :error
    end
  end

  defp dynamic(atoms, atom, arity) do
    case atom(atoms, atom) do
      {:ok, name} -> {:dynamic, {name, arity}}
      _ -> :error
    end
  end

  defp flatten({:remote, {module, name, arity}}), do: {:remote, module, name, arity}
  defp flatten({kind, {name, arity}}), do: {kind, name, arity}

  ## Tables

  defp imports(%{"ImpT" => <<count::32, rest::binary>>}, atoms)
       when count * 12 == byte_size(rest) do
    entries =
      for <<module::32, name::32, arity::32 <- rest>> do
        with {:ok, module} <- atom(atoms, module),
             {:ok, name} <- atom(atoms, name),
             do: {module, name, arity}
      end

    if Enum.any?(entries, &match?({:error, _}, &1)),
      do: {:error, :malformed},
      else: {:ok, List.to_tuple(entries)}
  end

  defp imports(%{"ImpT" => _}, _atoms), do: {:error, :malformed}
  defp imports(_chunks, _atoms), do: {:error, {:missing_chunk, "ImpT"}}

  # The label of each anonymous function, by its index.
  defp funs(%{"FunT" => <<count::32, rest::binary>>}) when count * 24 == byte_size(rest),
    do: {:ok, List.to_tuple(for <<_name::32, _arity::32, label::32, _::96 <- rest>>, do: label)}

  defp funs(%{"FunT" => _}), do: {:error, :malformed}
  defp funs(_chunks), do: {:ok, {}}

  defp atom(atoms, index) when index >= 1 and index <= tuple_size(atoms),
    do: {:ok, elem(atoms, index - 1)}

  defp atom(_atoms, _index), do: {:error, :malformed}
end
