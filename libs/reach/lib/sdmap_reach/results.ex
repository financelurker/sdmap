# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Results do
  @moduledoc """
  Whether code runs that a method only hands back, such as in a stream or a publisher:

      Mono<Order> store(Order order) { return Mono.fromCallable(() -> save(order)); }

  saves nothing by itself. Who calls it decides: one that waits for the result, or gives it
  to a framework that does, makes it run; one that hands it on leaves it to its own callers;
  one that leaves it alone, never runs it.

  An analyzer of a language leaves in a `control_flow` what the code tells (`results`,
  for this alone), by the number of a node:

    * `calls`: how far a call, or a lambda placed there, has its result fetched: where the
      caller of the method leaves alone what that returns, where it starts it, and where it
      fetches it whole. Each is `all`, `first` (started), `none` or `unknown`;
    * `used`: the lambdas that run only if the result of the method is used, with what surely
      runs them: `first`, `all`, or `unknown`.

  The analyzer of a framework names the methods whose result that fetches (`result_used`).

  `settle/4` follows each method to its callers once:

    * a link to a lambda in `used` is no longer only possible (`runs`) where every caller
      that uses the result at all fetches it far enough;
    * a call whose result is never fetched has `unused: true` if the method calls and does
      nothing but in such lambdas. A chain does not follow it.

  How far the result of a method is fetched only ever gets less while its callers are read,
  at most twice, so the work grows with the calls.
  """

  alias SdmapReach.{CallTargets, Dispatch, Effects, Origins}
  alias SdmapSdk.{Element, Link}

  @unknown ["unknown", "unknown", "unknown"]
  @rank %{"none" => 0, "unknown" => 1, "first" => 2, "all" => 3}

  @doc "The links as the module says. `targets` is what the calls run."
  @spec settle([Element.t()], [Link.t()], CallTargets.t(), %{String.t() => Element.t()}) ::
          [Link.t()]
  def settle(elements, links, targets, by_id) do
    results = for %{type: "function"} = e <- elements, r = results(e), into: %{}, do: {e.id, r}

    if results == %{} do
      links
    else
      entered =
        for %{attributes: %{"result_used" => true}} = e <- elements, into: MapSet.new(), do: e.id

      settled(links, results, entered, targets, by_id)
    end
  end

  defp results(%Element{attributes: %{"control_flow" => %{"results" => results} = flow}}) do
    nodes = List.to_tuple(flow["nodes"])
    by_key = fn i -> elem(nodes, String.to_integer(i))["method"] end

    calls =
      for {i, fetched} <- results["calls"], reduce: %{} do
        calls -> Map.update(calls, by_key.(i), fetched, &most(&1, fetched))
      end

    %{calls: calls, used: Map.new(results["used"], fn {i, how} -> {by_key.(i), how} end)}
  end

  defp results(_element), do: nil

  # Of several calls of a method, the one that fetches most counts.
  defp most(one, other),
    do: Enum.zip_with(one, other, fn a, b -> Enum.max_by([a, b], &@rank[&1]) end)

  defp settled(links, results, entered, targets, by_id) do
    asked = for {id, r} <- results, asks?(r), into: MapSet.new(), do: id
    implementations = CallTargets.implementations(targets, by_id)

    # The methods that a call may name to run one of these.
    named =
      for {id, methods} <- implementations,
          Enum.any?(methods, &(&1.id in asked)),
          into: asked,
          do: id

    reached = if MapSet.size(asked) > 0, do: CallTargets.reached(targets), else: %{}

    calls =
      for %Link{type: "calls"} = l <- links, l.to in named do
        to = Dispatch.followed_in(l, reached[{l.from, l.to}], implementations, by_id)
        {l, by_use(l, results, by_id), to}
      end

    callers =
      for {l, by_use, to} <- calls, id <- to, id in asked, reduce: %{} do
        callers -> Map.update(callers, id, [{l.from, by_use}], &[{l.from, by_use} | &1])
      end

    fetched = fetched(asked, callers, entered)
    sure = for id <- asked, {key, how} <- results[id].used, runs?(fetched[id], how), do: {id, key}
    leaving = leaving(links, results, implementations, by_id)

    unused =
      for {l, ["none", "none", "none"], to} <- calls,
          not Enum.any?(to, &is_map_key(leaving, &1)),
          do: {l.from, l.to}

    marked(links, MapSet.new(sure), MapSet.new(unused), by_id)
  end

  defp by_use(l, results, by_id) do
    case results[l.from] do
      %{calls: calls} -> Map.get(calls, by_id[l.to].key, @unknown)
      nil -> @unknown
    end
  end

  # Whether the callers of a method decide what runs.
  defp asks?(%{calls: calls, used: used}),
    do: used != %{} or Enum.any?(calls, fn {_key, by_use} -> passed_on?(by_use) end)

  defp passed_on?([none, start, whole]), do: none == "none" and [start, whole] != [none, none]

  defp runs?(fetched, how),
    do: how != "unknown" and fetched != "none" and @rank[fetched] >= @rank[how]

  # ---- How far the callers of each method fetch its result ----

  defp fetched(asked, callers, entered) do
    handing =
      for {id, from} <- callers, {caller, by_use} <- from, passed_on?(by_use), do: {caller, id}

    handing = Enum.group_by(handing, &elem(&1, 0), &elem(&1, 1))

    # Methods that only hand the result to each other have no caller that uses it.
    used =
      for id <- asked,
          id in entered or Enum.any?(Map.get(callers, id, []), &(not passed_on?(elem(&1, 1)))),
          do: id

    rooted = Origins.leading(used, handing)
    start = Map.new(asked, &{&1, if(is_map_key(rooted, &1), do: "all", else: "unknown")})
    lowered(Enum.sort(Map.keys(rooted)), start, callers, {handing, entered})
  end

  defp lowered([], fetched, _callers, _ctx), do: fetched

  defp lowered([id | rest], fetched, callers, {handing, entered} = ctx) do
    own = if id in entered, do: ["all"], else: []

    each =
      for {caller, by_use} <- Map.get(callers, id, []),
          how = by_caller(by_use, fetched[caller]),
          how != "none",
          do: how

    case Enum.min_by(own ++ each, &@rank[&1], fn -> "none" end) do
      how when :erlang.map_get(id, fetched) == how -> lowered(rest, fetched, callers, ctx)
      how -> lowered(Map.get(handing, id, []) ++ rest, Map.put(fetched, id, how), callers, ctx)
    end
  end

  defp by_caller([same, same, same], _fetched), do: same
  defp by_caller([none, _start, _whole], "none"), do: none
  defp by_caller([_none, start, _whole], "first"), do: start
  defp by_caller([_none, _start, whole], "all"), do: whole
  defp by_caller(_by_use, _unknown), do: "unknown"

  # ---- What a method does by itself ----

  # The methods that do something, or call something, where nobody uses their result, or
  # that other code intercepts, which may use it.
  defp leaving(links, results, implementations, by_id) do
    above =
      for({to, methods} <- implementations, %{id: id} <- methods, do: {id, to})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    {own, callers} =
      for l <- links, reduce: {[], above} do
        {own, callers} ->
          cond do
            l.type == "intercepts" -> {[l.to | own], callers}
            Effects.leaves?(l, by_id) -> {[l.from | own], callers}
            l.type != "calls" or only_used?(l, results, by_id) -> {own, callers}
            hd(by_use(l, results, by_id)) != "none" -> {[l.from | own], callers}
            true -> {own, Map.update(callers, l.to, [l.from], &[l.from | &1])}
          end
      end

    Origins.leading(own, callers)
  end

  defp only_used?(l, results, by_id) do
    with %{"runs" => "possible"} <- l.attributes,
         %{used: used} <- results[l.from],
         %{key: key} <- by_id[l.to] do
      is_map_key(used, key)
    else
      _ -> false
    end
  end

  # ---- The links ----

  defp marked(links, sure, unused, by_id) do
    for l <- links do
      cond do
        l.type != "calls" ->
          l

        MapSet.member?(unused, {l.from, l.to}) ->
          %{l | attributes: Map.put(l.attributes, "unused", true)}

        l.attributes["runs"] == "possible" and {l.from, by_id[l.to].key} in sure ->
          %{l | attributes: Map.delete(l.attributes, "runs")}

        true ->
          l
      end
    end
  end
end
