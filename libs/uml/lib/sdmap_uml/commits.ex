# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Commits do
  @moduledoc """
  Where the listeners of a sequence run that wait for the end of the sender's transaction.

  They stand where that is (`SdmapReach.Transaction`). A call with
  `propagation: requires_new` has a transaction of its own, and code in another thread or on
  the other side of a request has none of the caller's.

  Without a transaction in the diagram, the listener stays where the event is sent.
  """

  alias SdmapReach.{Blocks, Transaction}
  alias SdmapUml.Sequence

  @doc """
  The calls of an entry with this `scope`, with each such listener at the end of its
  transaction: a use of the contract that is `delivered`, `often` as its code sends the
  event.
  """
  @spec at_the_end([Sequence.call()], Transaction.scope()) :: [Sequence.call()]
  def at_the_end(calls, scope) do
    {calls, ended, _within} = inside(calls, scope, nil)
    calls ++ ended
  end

  # The calls in the transaction of a call with this scope, and what runs behind it.
  defp inside(calls, scope, within) do
    {calls, left} = walk(calls, Transaction.enter(within, scope))
    {ended, within} = Transaction.leave(within, scope, left)
    {calls, for({often, use} <- ended, do: %{use | often: often}), within}
  end

  defp walk(calls, within), do: Enum.flat_map_reduce(calls, within, &one/2)

  defp walk(calls, within, often) do
    {calls, left} = walk(calls, Transaction.under(within, often))
    {calls, Transaction.back(within, left)}
  end

  defp one(%{contract: _} = use, within) do
    {calls, within} = Enum.flat_map_reduce(use.calls, within, &handler(&1, use, &2))
    {[%{use | calls: calls}], within}
  end

  defp one(%{blocks: blocks, at: at} = node, within) do
    surely = for {:node, i} <- blocks, into: MapSet.new(), do: i
    repeated = blocks |> Blocks.repeated() |> MapSet.new()

    often = fn i ->
      cond do
        i in surely -> :once
        i in repeated -> :each
        true -> :sometimes
      end
    end

    {at, here} =
      at
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_reduce(within && %{within | waiting: []}, fn {i, steps}, within ->
        {steps, within} =
          Enum.map_reduce(steps, within, fn {n, calls}, within ->
            {calls, within} = walk(calls, within, often.(i))
            {{n, calls}, within}
          end)

        {{i, steps}, within}
      end)

    {[%{node | at: Map.new(at)}], within && joined(here, within)}
  end

  defp one(%{unknown: calls} = node, within) do
    {calls, within} = walk(calls, within, :sometimes)
    {[%{node | unknown: calls}], within}
  end

  defp one(%{choice: _, of: ways} = node, within) do
    {ways, within} = Enum.map_reduce(ways, within, &walk(&1, &2, :sometimes))
    {[%{node | of: ways}], within}
  end

  defp one(%{alternatives: [call]} = node, within) do
    {[call | ended], within} = called(call, within)
    {[%{node | alternatives: [call]} | ended], within}
  end

  defp one(%{alternatives: calls} = node, within) do
    {calls, left} =
      Enum.map_reduce(calls, Transaction.under(within, :sometimes), &called/2)

    ended = for [_ | ended] <- calls, use <- ended, do: sometimes(use)
    {[%{node | alternatives: Enum.map(calls, &hd/1)} | ended], Transaction.back(within, left)}
  end

  defp one(%{parallel: parts} = node, within) do
    {parts, within} =
      Enum.map_reduce(parts, within, fn
        {:rest, calls}, within ->
          {calls, within} = walk(calls, within)
          {{:rest, calls}, within}

        {kind, calls}, within ->
          {calls, _none} = walk(calls, nil)
          {{kind, calls}, within}
      end)

    {[%{node | parallel: parts}], within}
  end

  defp one(%{calls: _} = call, within), do: called(call, within)
  defp one(node, within), do: {[node], within}

  # What a step sends that stands at several nodes waits once.
  defp joined(here, within) do
    here = here.waiting |> Enum.reverse() |> Enum.uniq() |> Enum.reverse()
    %{within | waiting: here ++ within.waiting}
  end

  defp sometimes(%{often: :once} = use), do: %{use | often: :sometimes}
  defp sometimes(use), do: use

  # A call, and behind it what its transaction ends with. Nothing of it runs in the
  # transaction of its caller in another thread.
  defp called(%{async: true} = call, within), do: {call |> in_one(nil) |> elem(0), within}
  defp called(call, within), do: in_one(call, within)

  defp in_one(call, within) do
    often = if Map.get(call, :runs, :always) == :always, do: :once, else: :sometimes
    {calls, ended, left} = inside(call.calls, call[:scope], Transaction.under(within, often))
    {[%{call | calls: calls} | ended], Transaction.back(within, left)}
  end

  # One that waits, or that runs as the message comes: in the transaction of the sender if
  # that waits for it.
  defp handler(%{end_of: at} = call, use, %{} = within) do
    {calls, left} = called(call, Transaction.waiting(within, at))
    use = use |> Map.delete(:frames) |> Map.merge(%{calls: calls, delivered: true, often: :once})
    {[], Transaction.wait(within, at, use, left)}
  end

  defp handler(call, use, within) do
    if use.event and call.method.id in use.synchronous,
      do: called(call, within),
      else: {call |> called(nil) |> elem(0), within}
  end
end
