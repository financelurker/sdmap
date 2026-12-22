# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Callbacks do
  @moduledoc """
  The callbacks of a behaviour, from the code of its function
  `behaviour_info/1`, which the compiler generates from the `@callback`
  and `@macrocallback` attributes of Elixir and the `-callback`
  attributes of Erlang. A release keeps no other record of them.

  The function selects on its argument (`select_val`): for `callbacks`
  and for `optional_callbacks` it moves a literal list of `{name, arity}`
  tuples (from the `LitT` chunk, `SdmapBeam.Literals`) or the empty list
  into its result and returns. Code of any other form gives no callbacks.
  """

  alias SdmapBeam.{Code, Literals, Term}

  # Opcodes, from lib/compiler/src/genop.tab of Erlang/OTP (Apache-2.0).
  @label 1
  @return 19
  @select_val 59
  @move 64
  @line 153

  @typedoc """
  A callback by its name and arity as written in the source (a macro
  callback is compiled to `MACRO-<name>` with one more argument), and
  whether the behaviour declares it optional.
  """
  @type callback :: %{
          name: String.t(),
          arity: non_neg_integer(),
          kind: :function | :macro,
          optional: boolean()
        }

  @doc """
  The callbacks of a module, sorted by name, arity and kind; none if it
  has no `behaviour_info/1` or its code or literals cannot be read.
  """
  @spec read(%{String.t() => binary()}, SdmapBeam.Atoms.t()) :: [callback()]
  def read(chunks, atoms) do
    with {:ok, [_ | _] = code} <- Code.instructions(chunks, atoms, {"behaviour_info", 1}),
         {:ok, literals} <- Literals.read(chunks),
         {:ok, cases} <- cases(code, atoms),
         {:ok, all} <- list(cases["callbacks"], code, literals),
         {:ok, optional} <- list(cases["optional_callbacks"], code, literals) do
      for {name, arity} <- all, uniq: true do
        callback(name, arity, {name, arity} in optional)
      end
      |> Enum.sort_by(&{&1.name, &1.arity, &1.kind})
    else
      _ -> []
    end
  end

  # The label of each atom that the function selects on.
  defp cases(code, atoms) do
    case Enum.drop_while(code, &(elem(&1, 0) in [@label, @line])) do
      [{@select_val, [_value, _fail, {:list, pairs}]} | _] ->
        cases =
          for [{2, atom}, {5, label}] <- Enum.chunk_every(pairs, 2),
              atom >= 1 and atom <= length(atoms),
              into: %{},
              do: {Enum.at(atoms, atom - 1), label}

        {:ok, cases}

      _ ->
        :error
    end
  end

  # The list that the code at a label returns.
  defp list(label, code, literals) when is_integer(label) do
    code
    |> Enum.drop_while(&(&1 != {@label, [{0, label}]}))
    |> Enum.reject(&(elem(&1, 0) in [@label, @line]))
    |> case do
      [{@move, [{2, 0}, {3, 0}]}, {@return, []} | _] -> {:ok, []}
      [{@move, [{:literal, i}, {3, 0}]}, {@return, []} | _] -> literal(literals, i)
      _ -> :error
    end
  end

  defp list(nil, _code, _literals), do: :error

  defp literal(literals, i) when i < tuple_size(literals) do
    with {:ok, list} when is_list(list) <- Term.decode(elem(literals, i)),
         pairs =
           for({:tuple, [{:atom, name}, arity]} <- list, is_integer(arity), do: {name, arity}),
         true <- length(pairs) == length(list) and Enum.all?(pairs, &(elem(&1, 1) >= 0)) do
      {:ok, pairs}
    else
      _ -> :error
    end
  end

  defp literal(_literals, _i), do: :error

  defp callback("MACRO-" <> name, arity, optional) when arity >= 1,
    do: %{name: name, arity: arity - 1, kind: :macro, optional: optional}

  defp callback(name, arity, optional),
    do: %{name: name, arity: arity, kind: :function, optional: optional}
end
