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
  module too). Calls whose target is known only at run time (`apply`,
  calls of a function value) and calls of built-in functions are not
  listed.

  The number of operands of each opcode is that of Erlang/OTP 29 (opcodes
  1 to #{191}), taken from `lib/compiler/src/genop.tab` of Erlang/OTP
  (https://github.com/erlang/otp, Apache-2.0); a file that uses a later
  opcode is reported as `{:unknown_opcode, n}`.
  """

  alias SdmapBeam.{Compact, Lines}

  # Operands per opcode, from opcode 1 on; derived from genop.tab of
  # Erlang/OTP 29 (Apache-2.0).
  @arities {
    1,
    3,
    0,
    2,
    3,
    2,
    2,
    3,
    2,
    4,
    5,
    2,
    3,
    2,
    3,
    2,
    1,
    1,
    0,
    0,
    0,
    0,
    2,
    1,
    1,
    2,
    4,
    4,
    4,
    4,
    4,
    4,
    4,
    4,
    4,
    4,
    4,
    3,
    3,
    3,
    3,
    3,
    3,
    3,
    2,
    2,
    2,
    2,
    2,
    2,
    2,
    2,
    2,
    2,
    2,
    2,
    2,
    3,
    3,
    3,
    1,
    2,
    1,
    2,
    3,
    3,
    3,
    3,
    3,
    2,
    1,
    1,
    0,
    1,
    1,
    3,
    2,
    2,
    2,
    5,
    5,
    5,
    4,
    2,
    1,
    1,
    2,
    2,
    5,
    5,
    5,
    2,
    1,
    0,
    1,
    2,
    2,
    4,
    4,
    4,
    4,
    3,
    1,
    2,
    1,
    1,
    1,
    2,
    6,
    3,
    5,
    1,
    2,
    2,
    3,
    5,
    7,
    7,
    7,
    5,
    3,
    2,
    2,
    5,
    6,
    2,
    2,
    2,
    2,
    1,
    3,
    4,
    0,
    8,
    6,
    2,
    6,
    5,
    4,
    5,
    4,
    5,
    4,
    3,
    3,
    3,
    3,
    3,
    0,
    1,
    1,
    7,
    1,
    5,
    5,
    2,
    3,
    3,
    4,
    0,
    0,
    2,
    2,
    2,
    3,
    4,
    3,
    2,
    2,
    4,
    3,
    1,
    2,
    1,
    1,
    1,
    6,
    3,
    0,
    1,
    5,
    3,
    2,
    4,
    6,
    2,
    4,
    3,
    6,
    3,
    5
  }

  @label 1
  @func_info 2
  @int_code_end 3
  @calls [4, 5, 6]
  @calls_ext [7, 8, 78]
  @make_fun2 103
  @make_fun3 171
  @line 153

  @typedoc """
  A call: of a function of the same module by its name and arity
  (`:local`), of a function of a module by the module's atom, the name
  and the arity (`:remote`), or the creation of an anonymous function
  whose code is the function of the same module with that name and arity
  (`:fun`).
  """
  @type call ::
          {:local, String.t(), non_neg_integer()}
          | {:remote, String.t(), String.t(), non_neg_integer()}
          | {:fun, String.t(), non_neg_integer()}

  @typedoc """
  A function: its name and arity as in the file, its first line (`nil`
  if the file records none) and its calls in the order of the code, each
  as often as the code makes it.
  """
  @type function_code :: %{
          name: String.t(),
          arity: non_neg_integer(),
          line: pos_integer() | nil,
          calls: [call()]
        }

  @typedoc "Why the code of a module cannot be read."
  @type reason :: :malformed | {:missing_chunk, String.t()} | {:unknown_opcode, pos_integer()}

  @doc """
  The functions of a module in the order of its code. Needs the atom table
  (`SdmapBeam.Atoms.read/1`) to name them.
  """
  @spec read(%{String.t() => binary()}, SdmapBeam.Atoms.t()) ::
          {:ok, [function_code()]} | {:error, reason()}
  def read(%{"Code" => code} = chunks, atoms) do
    atoms = List.to_tuple(atoms)

    with {:ok, instructions} <- instructions(code),
         {:ok, imports} <- imports(chunks, atoms),
         {:ok, funs} <- funs(chunks),
         {:ok, lines} <- Lines.items(chunks),
         {:ok, functions, labels} <- functions(instructions, atoms, List.to_tuple(lines)) do
      resolve(functions, labels, imports, funs)
    end
  end

  def read(_chunks, _atoms), do: {:error, {:missing_chunk, "Code"}}

  ## Instructions

  defp instructions(<<header_size::32, rest::binary>>) when header_size <= byte_size(rest) do
    <<header::binary-size(^header_size), stream::binary>> = rest

    case header do
      <<0::32, max_opcode::32, _::binary>> when max_opcode > tuple_size(@arities) ->
        {:error, {:unknown_opcode, max_opcode}}

      <<0::32, _max_opcode::32, _labels::32, _funs::32, _::binary>> ->
        decode(stream, [])

      _ ->
        {:error, :malformed}
    end
  end

  defp instructions(_code), do: {:error, :malformed}

  defp decode(<<>>, acc), do: {:ok, Enum.reverse(acc)}
  defp decode(<<@int_code_end, _::binary>>, acc), do: {:ok, Enum.reverse(acc)}

  defp decode(<<opcode, rest::binary>>, acc)
       when opcode >= 1 and opcode <= tuple_size(@arities) do
    with {:ok, operands, rest} <- operands(elem(@arities, opcode - 1), rest, []) do
      decode(rest, keep(opcode, operands, acc))
    end
  end

  defp decode(<<opcode, _::binary>>, _acc), do: {:error, {:unknown_opcode, opcode}}

  defp operands(0, rest, acc), do: {:ok, Enum.reverse(acc), rest}

  defp operands(n, rest, acc) do
    with {:ok, operand, rest} <- Compact.operand(rest), do: operands(n - 1, rest, [operand | acc])
  end

  # Only the instructions that name functions, labels and lines are kept.
  defp keep(opcode, operands, acc)
       when opcode in [@label, @func_info, @make_fun2, @make_fun3, @line] or
              opcode in @calls or opcode in @calls_ext,
       do: [{opcode, operands} | acc]

  defp keep(_opcode, _operands, acc), do: acc

  ## Functions

  # Splits the instructions into functions: {name, arity, line, calls},
  # with the calls still naming labels, imports and anonymous functions,
  # and a map from each label to the function it belongs to.
  defp functions(instructions, atoms, lines) do
    initial = %{current: nil, line: nil, functions: [], labels: %{}}

    instructions
    |> Enum.reduce_while({:ok, initial}, fn instruction, {:ok, state} ->
      case step(instruction, state, atoms, lines) do
        {:ok, state} -> {:cont, {:ok, state}}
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

  defp step({@func_info, [{2, _module}, {2, name}, {0, arity}]}, state, atoms, _lines) do
    with {:ok, name} <- atom(atoms, name) do
      line = if state.line in [nil, 0], do: nil, else: state.line
      state = finish(state)
      {:ok, %{state | current: %{name: name, arity: arity, line: line, calls: []}}}
    end
  end

  defp step({@label, [{0, label}]}, %{current: nil} = state, _atoms, _lines),
    do: {:ok, %{state | labels: Map.put(state.labels, label, nil)}}

  defp step({@label, [{0, label}]}, state, _atoms, _lines) do
    %{name: name, arity: arity} = state.current
    {:ok, %{state | labels: Map.put(state.labels, label, {name, arity})}}
  end

  defp step({_opcode, _operands}, %{current: nil}, _atoms, _lines), do: {:error, :malformed}

  defp step({opcode, [_arity, {5, label} | _]}, state, _atoms, _lines) when opcode in @calls,
    do: {:ok, add(state, {:label, label})}

  defp step({opcode, [_arity, {0, import} | _]}, state, _atoms, _lines)
       when opcode in @calls_ext,
       do: {:ok, add(state, {:import, import})}

  defp step({@make_fun2, [{0, fun}]}, state, _atoms, _lines), do: {:ok, add(state, {:fun, fun})}

  defp step({@make_fun3, [{0, fun} | _]}, state, _atoms, _lines),
    do: {:ok, add(state, {:fun, fun})}

  defp step(_instruction, _state, _atoms, _lines), do: {:error, :malformed}

  defp add(state, call), do: update_in(state.current.calls, &[call | &1])

  defp finish(%{current: nil} = state), do: state

  defp finish(state) do
    function = %{state.current | calls: Enum.reverse(state.current.calls)}
    %{state | current: nil, functions: [function | state.functions]}
  end

  defp resolve(functions, labels, imports, funs) do
    result =
      Enum.reduce_while(functions, [], fn function, acc ->
        case resolve_calls(function.calls, labels, imports, funs) do
          {:ok, calls} -> {:cont, [%{function | calls: calls} | acc]}
          :error -> {:halt, :error}
        end
      end)

    if result == :error, do: {:error, :malformed}, else: {:ok, Enum.reverse(result)}
  end

  defp resolve_calls(calls, labels, imports, funs) do
    resolved =
      for call <- calls do
        case call do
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
