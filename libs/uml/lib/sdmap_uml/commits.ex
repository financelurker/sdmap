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
  transaction: a use of the contract that is `delivered`, `maybe` if the code only sends
  the event on some of its ways, `:each` if it may send it again and again.
  """
  @spec at_the_end([Sequence.call()], Transaction.scope()) :: [Sequence.call()]
  def at_the_end(calls, scope) do
    {calls, waiting} = walk(calls, scope in [:joins, :own])
    calls ++ Transaction.in_order(waiting)
  end

  # The calls, and what waits for the end of the transaction in which they run, if in one.
  defp walk(calls, in_one?) do
    {calls, waiting} = calls |> Enum.map(&one(&1, in_one?)) |> Enum.unzip()
    {Enum.concat(calls), Enum.concat(waiting)}
  end

  defp one(%{contract: _} = use, in_one?) do
    {calls, waiting} =
      use.calls |> Enum.map(&handler(&1, use, in_one?)) |> Enum.unzip()

    {[%{use | calls: Enum.concat(calls)}], Enum.concat(waiting)}
  end

  defp one(%{blocks: blocks, at: at} = node, in_one?) do
    surely = for {:node, i} <- blocks, into: MapSet.new(), do: i
    repeated = blocks |> Blocks.repeated() |> MapSet.new()

    {at, waiting} =
      Enum.map_reduce(at, [], fn {i, steps}, waiting ->
        {steps, found} =
          Enum.map_reduce(steps, [], fn {n, calls}, found ->
            {calls, new} = walk(calls, in_one?)
            {{n, calls}, [{i, new} | found]}
          end)

        {{i, steps}, found ++ waiting}
      end)

    how = &if(&1 in repeated, do: :each, else: true)

    waiting =
      for {i, found} <- Enum.sort_by(waiting, &elem(&1, 0)),
          do: if(i in surely, do: found, else: maybe(found, how.(i)))

    {[%{node | at: Map.new(at)}], waiting |> Enum.concat() |> Enum.uniq()}
  end

  defp one(%{unknown: calls} = node, in_one?) do
    {calls, waiting} = walk(calls, in_one?)
    {[%{node | unknown: calls}], maybe(waiting)}
  end

  defp one(%{choice: _, of: ways} = node, in_one?) do
    {ways, waiting} = ways |> Enum.map(&walk(&1, in_one?)) |> Enum.unzip()
    {[%{node | of: ways}], waiting |> Enum.concat() |> maybe()}
  end

  defp one(%{alternatives: calls} = node, in_one?) do
    {calls, waiting} = calls |> Enum.map(&called(&1, in_one?)) |> Enum.unzip()
    waiting = Enum.concat(waiting)
    waiting = if match?([_], calls), do: waiting, else: maybe(waiting)
    one? = match?([_], calls)
    ended = for [_ | ended] <- calls, use <- ended, do: %{use | maybe: use.maybe || not one?}
    {[%{node | alternatives: Enum.map(calls, &hd/1)} | ended], waiting}
  end

  defp one(%{parallel: parts} = node, in_one?) do
    {parts, waiting} =
      parts
      |> Enum.map(fn {kind, calls} ->
        {calls, waiting} = walk(calls, kind == :rest and in_one?)
        {{kind, calls}, waiting}
      end)
      |> Enum.unzip()

    {[%{node | parallel: parts}], Enum.concat(waiting)}
  end

  defp one(%{calls: _} = call, in_one?), do: called(call, in_one?)
  defp one(node, _in_one?), do: {[node], []}

  # A call, and behind it what its transaction ends with.
  defp called(call, in_one?) do
    scope = call[:scope]
    in_one? = in_one? and call[:async] != true and scope != :none
    begins? = Transaction.opens?(scope, in_one?)
    {calls, waiting} = walk(call.calls, in_one? or begins?)
    waiting = if Map.get(call, :runs, :always) == :always, do: waiting, else: maybe(waiting)
    call = %{call | calls: calls}
    if begins?, do: {[call | Transaction.in_order(waiting)], []}, else: {[call], waiting}
  end

  # One that waits, or that runs as the message comes: in the transaction of the sender if
  # that waits for it.
  defp handler(%{end_of: at} = call, use, true) do
    {calls, waiting} = called(call, at == :before)
    use = use |> Map.delete(:frames) |> Map.merge(%{calls: calls, delivered: true, maybe: false})
    {[], [{at, use} | waiting]}
  end

  defp handler(call, use, in_one?),
    do: called(call, in_one? and use.event and call.method.id in use.synchronous)

  defp maybe(waiting, how \\ true)

  defp maybe(waiting, :each), do: for({at, use} <- waiting, do: {at, %{use | maybe: :each}})

  defp maybe(waiting, true),
    do: for({at, use} <- waiting, do: {at, %{use | maybe: use.maybe || true}})
end
