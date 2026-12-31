# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Overwritten do
  @moduledoc """
  The lambdas and method references that a method puts into a variable which it never reads
  again before the variable gets another value, or the method ends:

      Runnable task = () -> first();  // never runs
      task = () -> second();
      task.run();

  The bytecode is followed from the store to the first instruction on each way that reads
  the variable or writes it, also into the handlers of a `try`.
  """

  alias SdmapJavaArchive.ControlFlow

  @doc "The instructions, by pc, that make such a lambda."
  @spec read([{non_neg_integer(), ControlFlow.instruction()}], [ControlFlow.handler()]) ::
          MapSet.t(non_neg_integer())
  def read(instructions, handlers) do
    case kept(instructions, []) do
      [] ->
        MapSet.new()

      kept ->
        code = code(instructions, %{})

        for {pc, at, slot} <- kept,
            not read?(next(at, code, handlers), slot, code, handlers),
            into: MapSet.new(),
            do: pc
    end
  end

  # The lambdas that the next instruction stores in a variable.
  defp kept([{pc, {:lambda, _, _}}, {at, {:store, slot}} | rest], found),
    do: kept(rest, [{pc, at, slot} | found])

  defp kept([_ | rest], found), do: kept(rest, found)
  defp kept([], found), do: found

  # Each instruction with the pc of the one behind it.
  defp code([{pc, instruction} | rest], code),
    do: code(rest, Map.put(code, pc, {instruction, rest |> List.first({nil, nil}) |> elem(0)}))

  defp code([], code), do: code

  defp read?(open, slot, code, handlers, seen \\ %{})
  defp read?([], _slot, _code, _handlers, _seen), do: false

  defp read?([pc | open], slot, code, handlers, seen) do
    cond do
      is_map_key(seen, pc) ->
        read?(open, slot, code, handlers, seen)

      match?({{:load, ^slot}, _}, code[pc]) ->
        true

      match?({{:store, ^slot}, _}, code[pc]) ->
        read?(open, slot, code, handlers, Map.put(seen, pc, true))

      true ->
        read?(next(pc, code, handlers) ++ open, slot, code, handlers, Map.put(seen, pc, true))
    end
  end

  defp next(pc, code, handlers) do
    {instruction, behind} = code[pc]
    caught = for {start, stop, handler, _} <- handlers, pc >= start and pc < stop, do: handler
    on = if behind == nil or ends?(instruction), do: [], else: [behind]
    on ++ ControlFlow.targets(instruction) ++ caught
  end

  defp ends?({:goto, _}), do: true
  defp ends?(instruction) when is_tuple(instruction), do: elem(instruction, 0) == :switch
  defp ends?(instruction), do: instruction in [:throw, :return, :ret]
end
