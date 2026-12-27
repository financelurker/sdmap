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

  Before it closes a resource that a call gives, javac checks that it is not
  null. The source has no such condition, so `read/2` takes it out. A
  condition that the source has in a `finally` block stays.
  """

  alias SdmapJavaArchive.ControlFlow

  @typedoc "A range of the code: its first instruction and the one after it."
  @type range :: {non_neg_integer(), non_neg_integer()}

  @typep code :: [{non_neg_integer(), ControlFlow.instruction()}]

  @doc """
  The ranges of the copies of each cleanup with at least two, sorted, from
  the instructions of a method as they are in the class file, and these
  instructions with `:nothing` for the checks of resources.
  """
  @spec read(code(), [ControlFlow.handler()]) :: {[[range()]], code()}
  def read(instructions, []), do: {[], instructions}

  def read(instructions, handlers) do
    code = List.to_tuple(instructions)
    at = instructions |> Enum.with_index() |> Map.new(fn {{pc, _}, i} -> {pc, i} end)

    {cleanups, checks} =
      handlers
      |> Enum.filter(fn {_, _, _, type} -> type in [nil, "java.lang.Throwable"] end)
      |> Enum.group_by(&elem(&1, 2), &elem(&1, 1))
      |> Enum.sort()
      |> Enum.flat_map(&cleanup(&1, code, at))
      |> Enum.unzip()

    {Enum.reject(cleanups, &match?([_], &1)), without(instructions, Enum.concat(checks))}
  end

  # The ranges of a cleanup, and the pcs of the checks in them.
  defp cleanup({handler, stops}, code, at) do
    case body(code, at, at[handler]) do
      {{first, _} = body, last} ->
        copies =
          for i <- stops |> Enum.map(&at[&1]) |> Enum.uniq(),
              i not in at[handler]..last,
              copy <- copy(code, at, body, i),
              do: copy

        checks =
          for i <- [first | Enum.map(copies, &elem(&1, 0))],
              checked?(code, at, body),
              do: [pc(code, i), pc(code, i + 1)]

        ranges = [{at[handler], last} | copies] |> Enum.sort() |> Enum.map(&pcs(&1, code))
        [{ranges, Enum.concat(checks)}]

      nil ->
        []
    end
  end

  defp without(instructions, []), do: instructions

  defp without(instructions, checks) do
    checks = MapSet.new(checks)
    for {pc, i} <- instructions, do: {pc, if(pc in checks, do: :nothing, else: i)}
  end

  # Whether the cleanup closes a resource unless that is null.
  defp checked?(code, at, {first, last}),
    do: close(code, at, first) == last and match?({:if, _, _, _}, instruction(code, first + 1))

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

  defp same({:load, a}, {:load, b}, slots), do: Map.get(slots, a, a) == b && slots
  defp same({:iinc, a, by}, {:iinc, b, by}, slots), do: Map.get(slots, a, a) == b && slots

  defp same({:if, on, relation, _}, {:if, on, relation, _}, slots), do: slots
  defp same({:goto, _}, {:goto, _}, slots), do: slots

  defp same({:switch, _, a}, {:switch, _, b}, slots),
    do: Enum.map(a, &elem(&1, 0)) == Enum.map(b, &elem(&1, 0)) && slots

  defp same(a, a, slots), do: slots
  defp same(_a, _b, _slots), do: false
end
