# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Cleanups do
  @moduledoc """
  The copies that javac makes of code which the source has once: a
  `finally` block, and the `close()` of a `try (…)`. Each way out of the
  protected code gets a copy: the normal one, each `return`, `break` and
  `continue`, and the handler of any exception, which throws the exception
  again afterwards.

  The copy in the handler shows what the code is. The others start where a
  protected range ends, and have the same instructions, but for the slots
  of variables and the places they jump to. Code in another shape has no
  copies.
  """

  alias SdmapJavaArchive.ControlFlow

  @typedoc "A range of the code: its first instruction and the one after it."
  @type range :: {non_neg_integer(), non_neg_integer()}

  @doc """
  The ranges of the copies of each cleanup with at least two, sorted, from
  the instructions of a method as they are in the class file.
  """
  @spec find([{non_neg_integer(), ControlFlow.instruction()}], [ControlFlow.handler()]) ::
          [[range()]]
  def find(_instructions, []), do: []

  def find(instructions, handlers) do
    code = List.to_tuple(instructions)
    at = instructions |> Enum.with_index() |> Map.new(fn {{pc, _}, i} -> {pc, i} end)

    handlers
    |> Enum.filter(fn {_, _, _, type} -> type in [nil, "java.lang.Throwable"] end)
    |> Enum.group_by(&elem(&1, 2), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.flat_map(fn {handler, stops} ->
      with {body, last} <- body(code, at, at[handler]),
           starts =
             stops |> Enum.uniq() |> Enum.map(&at[&1]) |> Enum.reject(&(&1 in at[handler]..last)),
           [_ | _] = copies <- Enum.flat_map(starts, &copy(code, at, body, &1)) do
        [[{at[handler], last} | copies] |> Enum.sort() |> Enum.map(&pcs(&1, code))]
      else
        _ -> []
      end
    end)
  end

  defp pcs({first, last}, code), do: {pc(code, first), pc(code, last)}

  defp pc(code, i), do: if(i < tuple_size(code), do: code |> elem(i) |> elem(0), else: :end)

  defp instruction(code, i),
    do: if(i in 0..(tuple_size(code) - 1), do: code |> elem(i) |> elem(1))

  # The cleanup in a handler, as the indexes of its first and last
  # instruction, and the last one of the handler, which throws again.
  defp body(_code, _at, nil), do: nil

  defp body(code, at, handler) do
    with {:store, e} <- instruction(code, handler),
         last when last != nil <- throws_again(code, handler + 1, e) do
      case close(code, at, handler + 1) do
        nil when last - 2 > handler -> {{handler + 1, last - 2}, last}
        nil -> nil
        close -> {{handler + 1, close}, last}
      end
    else
      _ -> nil
    end
  end

  defp throws_again(code, i, e) do
    case {instruction(code, i), instruction(code, i + 1)} do
      {nil, _} -> nil
      {{:store, ^e}, _} -> nil
      {{:load, ^e}, :throw} -> i + 1
      _ -> throws_again(code, i + 1, e)
    end
  end

  # if (r != null) try { r.close(); } catch (Throwable x) { e.addSuppressed(x); }
  defp close(code, at, first) do
    close =
      case {instruction(code, first), instruction(code, first + 1)} do
        {{:load, r}, {:if, :null, :eq, _}} ->
          if instruction(code, first + 2) == {:load, r}, do: first + 3

        {{:load, _}, _} ->
          first + 1

        _ ->
          nil
      end

    with true <- close != nil,
         {:call, {_, "close", "()V"}, _} <- instruction(code, close),
         {:goto, after_close} <- instruction(code, close + 1),
         {:call, {"java.lang.Throwable", "addSuppressed", _}, _} <-
           instruction(code, (at[after_close] || 0) - 1) do
      close
    else
      _ -> nil
    end
  end

  # The copy of the body that starts at `start`, if there is one.
  defp copy(code, at, {first, last}, start) when is_integer(start) do
    0..(last - first)
    |> Enum.reduce_while(%{}, fn i, slots ->
      a = instruction(code, first + i)
      b = instruction(code, start + i)

      with true <- jumps(a, at, first, last) == jumps(b, at, start, start + last - first),
           %{} = slots <- same(a, b, slots) do
        {:cont, slots}
      else
        _ -> {:halt, nil}
      end
    end)
    |> case do
      nil -> []
      _slots -> [{start, start + last - first + 1}]
    end
  end

  defp copy(_code, _at, _body, _start), do: []

  # Where an instruction jumps to within the copy; all other places are
  # one way out.
  defp jumps(nil, _at, _first, _last), do: nil

  defp jumps(instruction, at, first, last) do
    for t <- ControlFlow.targets(instruction),
        do: if(at[t] in first..last, do: at[t] - first, else: :out)
  end

  # Whether two instructions do the same, with the slots of the variables
  # that the copies store in.
  defp same({:store, a}, {:store, b}, slots), do: Map.put(slots, a, b)

  defp same({kind, a}, {kind, b}, slots) when kind in [:load, :iinc],
    do: Map.get(slots, a, a) == b && slots

  defp same({:if, on, relation, _}, {:if, on, relation, _}, slots), do: slots
  defp same({:goto, _}, {:goto, _}, slots), do: slots

  defp same({:switch, _, a}, {:switch, _, b}, slots),
    do: Enum.map(a, &elem(&1, 0)) == Enum.map(b, &elem(&1, 0)) && slots

  defp same(a, a, slots), do: slots
  defp same(_a, _b, _slots), do: false
end
