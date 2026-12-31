# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.EventPhases do
  @moduledoc """
  Whether a `@TransactionalEventListener` runs for the events that the code publishes.

  Spring calls it in a phase of the transaction in which the event is published, and drops
  the event if there is none:

      public void place(Order o) {            // no @Transactional here or above
        events.publishEvent(new Placed(o));   // no listener with a phase hears it
      }

  | The event is published | before and after commit | after rollback | after completion |
  |---|---|---|---|
  | in a transaction that commits | runs | only if it fails | runs |
  | in one that may be rolled back, or before the method surely fails | may run | may run | runs |
  | in none | only with `fallbackExecution` | the same | the same |

  A `listens` link gets `runs: possible` unless the listener surely runs for each place that
  publishes the event. What a listener publishes is not judged, as it runs in the
  transaction of the one that it listens to. A repository publishes in a transaction of its
  own.

  Each link and each publishing call is looked at once.
  """

  alias SdmapJavaFlow.Undoing
  alias SdmapSdk.Link
  alias SdmapSpring.{Java, Transactions}

  @listener "org.springframework.transaction.event.TransactionalEventListener"

  @doc """
  The `links` that the analyzer found with that. `input` has the elements and links of the
  map, `base` the classes, and `transactions` those of each group of artifacts.
  """
  @spec settled([Link.t()], map(), Java.base(), [Transactions.t()]) :: [Link.t()]
  def settled(links, input, base, transactions) do
    phased = for %{type: "listens", attributes: %{"phase" => _}} = l <- links, do: l

    if phased == [] do
      links
    else
      heard = MapSet.new(phased, & &1.to)
      listening = listening(links, input.links)
      methods = Map.new(input.elements, &{&1.id, &1})

      anyway =
        for l <- phased, anyway?(base.java, methods[l.from]), into: MapSet.new(), do: l.from

      ends =
        for %{type: "publishes", from: from, to: to, attributes: %{"nodes" => nodes}} <- links,
            to in heard and from not in listening,
            method = methods[from],
            i <- nodes,
            one <- ends(method, i, transactions),
            uniq: true,
            do: {to, one}

      ends = Enum.group_by(ends, &elem(&1, 0), &elem(&1, 1))
      Enum.map(links, &with_runs(&1, ends, anyway))
    end
  end

  defp with_runs(%{type: "listens", attributes: %{"phase" => phase} = a} = link, ends, anyway) do
    if Enum.all?(ends[link.to] || [], &runs?(phase, &1, link.from in anyway)),
      do: link,
      else: %{link | attributes: Map.put(a, "runs", "possible")}
  end

  defp with_runs(link, _ends, _anyway), do: link

  defp runs?(_phase, :none, anyway?), do: anyway?
  defp runs?("after_completion", _end, _anyway?), do: true
  defp runs?("after_rollback", _end, _anyway?), do: false
  defp runs?(_phase, how, _anyway?), do: how == :commit

  # The methods that listeners of events run, and those that these call.
  defp listening(links, all) do
    calls =
      for %{type: "calls", from: from, to: to} <- all, reduce: %{} do
        calls -> Map.update(calls, from, [to], &[to | &1])
      end

    listeners = for %{type: "listens", from: from} <- links, do: from
    listeners |> SdmapReach.Origins.leading(calls) |> Map.keys() |> MapSet.new()
  end

  defp anyway?(java, method) do
    java
    |> Java.find(Java.annotations(method), @listener)
    |> Enum.any?(&(get_in(&1, ["values", "fallbackExecution"]) == true))
  end

  # What becomes of the transaction at the node that publishes.
  defp ends(method, i, transactions) do
    fails? = not Undoing.returns?(method.attributes["control_flow"], i)

    for one <- transactions, state <- Transactions.at(one, method, i), uniq: true do
      cond do
        state in [:none, :request] -> :none
        state == :undone or fails? -> :maybe
        true -> :commit
      end
    end
  end
end
