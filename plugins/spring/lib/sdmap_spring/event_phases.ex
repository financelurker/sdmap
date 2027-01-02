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
  | in one that may be rolled back | may run | may run | runs |
  | in one that the method surely rolls back with an exception | never | runs | runs |
  | while it commits | only after it | only if it fails | runs |
  | once it has committed (`afterCommit`) | only after it | never | runs |
  | in none | only with `fallbackExecution` | the same | the same |

  A `listens` link gets `runs: possible` unless the listener surely runs for each place that
  publishes the event. It is left out, with a warning, if the listener runs for none of them,
  which takes that the map knows all these places, and that no caller decides on the transaction.
  If only the transaction decides, `fallback` says whether the listener runs without one, so
  that the diagram of one flow can tell.
  A listener that runs in the thread of the publisher publishes in the same transaction, or, if
  it runs once that has ended, in none. A repository publishes in a transaction of its own.

  Each link and each publishing call is looked at once.
  """

  alias SdmapJavaFlow.Undoing
  alias SdmapSdk.{Diagnostic, Element, Link}
  alias SdmapSpring.{Java, Transactions}

  @listener "org.springframework.transaction.event.TransactionalEventListener"

  @doc """
  The `links` that the analyzer found with that. `input` has the elements and links of the
  map, `base` the classes, and `transactions` those of each group of artifacts. `all_known?` tells
  whether the class of each event is known that the code publishes.
  """
  @spec settled([Link.t()], map(), Java.base(), [Transactions.t()], boolean()) ::
          {[Link.t()], [Diagnostic.t()]}
  def settled(links, input, base, transactions, all_known?) do
    phased = for %{type: "listens", attributes: %{"phase" => _}} = l <- links, do: l

    if phased == [] do
      {links, []}
    else
      heard = MapSet.new(phased, & &1.to)
      methods = Map.new(input.elements, &{&1.id, &1})

      anyway =
        for l <- phased,
            method = methods[l.from],
            anyway?(base.java, method),
            into: MapSet.new(),
            do: l.from

      ends =
        for %{type: "publishes", from: from, to: to} = link <- links,
            to in heard,
            one <- published(link, methods[from], transactions),
            uniq: true,
            do: {to, one}

      ends = Enum.group_by(ends, &elem(&1, 0), &elem(&1, 1))

      {never, links} =
        links
        |> Enum.map(&with_runs(&1, ends, anyway, all_known?))
        |> Enum.split_with(&is_tuple/1)

      {links, for({:never, link} <- never, do: unheard(methods[link.from], link))}
    end
  end

  defp with_runs(
         %{type: "listens", attributes: %{"phase" => phase} = a} = link,
         ends,
         anyway,
         all?
       ) do
    ends = ends[link.to] || []
    anyway? = link.from in anyway
    a = if told?(phase, ends, anyway?), do: Map.put(a, "fallback", anyway?), else: a

    case Enum.uniq(for one <- ends, do: runs(phase, one, anyway?)) do
      all when all in [[], [:always]] -> %{link | attributes: a}
      [:never] when all? -> {:never, link}
      _ -> %{link | attributes: Map.put(a, "runs", "possible")}
    end
  end

  defp with_runs(link, _ends, _anyway, _all?), do: link

  # Whether only the transaction decides if the listener runs: in each that an event is
  # published in, it surely does.
  defp told?(phase, ends, anyway?) do
    ends != [] and
      Enum.all?(ends -- [:none, :outside], &(runs(phase, &1, anyway?) == :always))
  end

  defp unheard(method, link) do
    Diagnostic.warning(
      :unheard_event,
      "#{method.key}: does not hear an event that it waits for (#{link.attributes["phase"]}), as " <>
        "it is only published outside of a transaction, or in one that is rolled back",
      %{"source" => method.source, "item" => "artifact", "element" => method.id}
    )
  end

  # Whether a listener with a phase runs for an event whose transaction ends so.
  defp runs(_phase, end_, true) when end_ in [:none, :outside], do: :always
  defp runs(_phase, :outside, _anyway?), do: :never
  defp runs(_phase, end_, _anyway?) when end_ in [:none, :unknown], do: :possible
  defp runs("before_commit", end_, _anyway?) when end_ in [:committing, :committed], do: :never
  defp runs("after_rollback", :committed, _anyway?), do: :never
  defp runs("after_completion", _end, _anyway?), do: :always
  defp runs("after_rollback", :rollback, _anyway?), do: :always
  defp runs(phase, :rollback, _anyway?) when phase in ~w(before_commit after_commit), do: :never
  defp runs("after_rollback", _end, _anyway?), do: :possible

  defp runs(_phase, how, _anyway?),
    do: if(how in [:commit, :committing, :committed], do: :always, else: :possible)

  defp anyway?(java, method) do
    java
    |> Java.find(Java.annotations(method), @listener)
    |> Enum.any?(&(get_in(&1, ["values", "fallbackExecution"]) == true))
  end

  # What becomes of the transactions in which a link publishes, where that is known.
  defp published(%{attributes: %{"nodes" => nodes} = a}, %Element{} = method, transactions) do
    ends = Enum.flat_map(nodes, &ends(method, &1, transactions))
    if a["heuristic"] == true, do: [:unknown | ends], else: ends
  end

  defp published(_link, _method, _transactions), do: [:unknown]

  # What becomes of the transaction at the node that publishes.
  defp ends(method, i, transactions) do
    for one <- transactions,
        state <- Transactions.at(one, method, i),
        uniq: true,
        do: end_of(state, one, method, i)
  end

  defp end_of(state, _transactions, _method, _i) when state in [:over, :outside, :request],
    do: :outside

  defp end_of(state, _transactions, _method, _i) when state in [:none, :committed], do: state

  defp end_of(state, transactions, method, i) do
    cond do
      Transactions.fails?(transactions, method, i) -> :rollback
      state == :lost -> :maybe
      state == :undone or not Undoing.returns?(method.attributes["control_flow"], i) -> :maybe
      state == :committing -> :committing
      true -> :commit
    end
  end
end
