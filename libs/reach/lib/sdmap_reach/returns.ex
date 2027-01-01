# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Returns do
  @moduledoc """
  Where a method goes on after a call whose aspects change how it ends, or after an event
  whose listener always throws.

  An analyzer of a language reads from the code that a call always throws,
  or that it may return. Code that intercepts the called method changes
  that: advice before it that always throws keeps the caller from what
  comes after a return, and advice around it that catches its exception
  lets the caller go on, or throws another one. So the map is only right
  once every analyzer has found its links, and `settle/3` corrects it once
  for all readers:

    * the edges of the caller's `control_flow` lead from the call to where
      the flow goes on;
    * a link of the caller that only nodes stand for that nothing reaches
      any more is gone, and one that only such nodes stand for that may
      run or not has `runs: possible`.

  For a call that always throws, the analyzer leaves in `returning` the
  edges as they were if it returned. They are for this alone; the map does
  not have them.

  Whether an advice catches an exception is certain only where it names the
  very class that is thrown; otherwise the caller may go on or not. So it is
  behind an interceptor whose code the map does not have, unless its concern
  tells: a transaction lets an exception pass, and a caller does not wait
  for code that runs asynchronously.

  Code that listens to an event at once (`SdmapReach.Concurrent.at_once?/1`) runs as if the
  sender called it. If it always throws, the sender does not go on, and neither does who
  calls the sender, if that then always throws, too. A listener that may throw is no other
  than a call that may.

  The work grows with the calls, and with the size of the control flows of
  the callers that it changes.
  """

  alias SdmapReach.{CallTargets, Concurrent, Passing}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link}

  # How a call ends: whether it returns, and what it throws if it does not
  # (the classes, or nil where the code does not tell).
  @typep ending :: {:yes | :maybe | :no, [String.t()] | nil}

  @doc """
  The elements and links as aspects change where callers go on, or nil if
  they change nothing. `targets` is what the calls of the whole map run.
  """
  @spec settle([Element.t()], [Link.t()], CallTargets.t(), %{String.t() => Element.t()}) ::
          {[Element.t()], [Link.t()], [Element.t()], [Link.t()]} | nil
  def settle(elements, links, targets, by_id) do
    codes = codes(links, by_id)

    changed =
      elements
      |> by_aspects(links, codes, targets, by_id)
      |> by_listeners(links, codes, fn -> targets end, by_id)

    if changed != %{}, do: corrected(elements, links, by_id, changed)
  end

  defp by_aspects(elements, links, codes, targets, by_id) do
    waiting =
      for %{id: id, attributes: %{"control_flow" => %{"returning" => _}}} <- elements, do: id

    if waiting != [] or codes != %{} do
      ctx = context(by_id, links, codes, targets)

      for {id, calls} <- callers(links, MapSet.new(waiting), ctx),
          {_, _, _} = c <- [caller(by_id[id], calls)],
          into: %{},
          do: {id, c}
    else
      %{}
    end
  end

  @doc """
  `by_id` with where methods go on after events whose listeners always throw, for an
  analyzer that asks before all links are known. What the calls run is only found if there
  is such a listener.
  """
  @spec after_events(%{String.t() => Element.t()}, [Link.t()]) :: %{String.t() => Element.t()}
  def after_events(by_id, links) do
    targets = fn -> CallTargets.find(Map.values(by_id), links) end

    %{}
    |> by_listeners(links, %{}, targets, by_id)
    |> Enum.reduce(by_id, fn {id, {flow, _, _}}, by_id -> with_flow(by_id, id, flow) end)
  end

  @doc """
  The calls that run or not, by the ids of the caller and the called
  method: those whose link has `runs: possible`.
  """
  @spec possible([Link.t()]) :: MapSet.t({String.t(), String.t()})
  def possible(links) do
    for %Link{type: "calls", attributes: %{"runs" => "possible"}} = l <- links,
        into: MapSet.new(),
        do: {l.from, l.to}
  end

  @doc """
  Whether code that intercepts a method leaves it as it is how a call of that
  ends, as far as the map tells: it catches nothing and always goes on.
  """
  @spec passes_on?(Element.t() | nil) :: boolean()
  def passes_on?(nil), do: false
  def passes_on?(element), do: code(element) == nil

  @doc """
  Whether a method always ends with an error, by its own code and by calls that always throw:
  not one that never ends, or that ends the program.
  """
  @spec always_throws?(Element.t() | nil) :: boolean()
  def always_throws?(%{attributes: %{"control_flow" => %{"truncated" => false} = flow}}) do
    reached = reach([0], next(flow["edges"]))
    kinds = for {node, i} <- Enum.with_index(flow["nodes"]), i in reached, do: node["kind"]
    "throw" in kinds and "return" not in kinds and "final" not in kinds
  end

  def always_throws?(_method), do: false

  @doc """
  Of the methods with these ids, those that `always_throws?/1`, where no code that intercepts
  them may keep the error from who is outside of it: `inside` takes the links of a method from
  the outside in and gives those that count.
  """
  @spec always_failing([String.t()], [Link.t()], %{String.t() => Element.t()}, ([Link.t()] ->
                                                                                  [Link.t()])) ::
          MapSet.t(String.t())
  def always_failing(ids, links, by_id, inside \\ & &1) do
    case ids |> Enum.uniq() |> Enum.filter(&always_throws?(by_id[&1])) do
      [] ->
        MapSet.new()

      ids ->
        index =
          Index.new(by_id, for(%{type: t} = l <- links, t in ["intercepts", "represents"], do: l))

        for id <- ids,
            index
            |> Index.interceptors(id)
            |> inside.()
            |> Enum.all?(&passes_on?(by_id[&1.from])),
            into: MapSet.new(),
            do: id
    end
  end

  @doc """
  The links, those to a contract that a method uses because it failed (`phase:
  after_throwing`) with `runs: possible` unless it always fails. One that has it already
  may not use the contract then either.
  """
  @spec after_failures([Link.t()], %{String.t() => Element.t()}) :: [Link.t()]
  def after_failures(links, by_id) do
    failed? = &match?(%{type: "publishes", attributes: %{"phase" => "after_throwing"}}, &1)
    sure = for(l <- links, failed?.(l), do: l.from) |> always_failing(links, by_id)

    Enum.map(links, fn l ->
      if failed?.(l) and l.from not in sure,
        do: %{l | attributes: Map.put(l.attributes, "runs", "possible")},
        else: l
    end)
  end

  @doc """
  The class of the error that a method always ends with, if it does nothing
  else in which another one may occur; else nil.
  """
  @spec only_throws(Element.t()) :: String.t() | nil
  def only_throws(%{
        attributes: %{"control_flow" => %{"truncated" => false, "regions" => []} = flow}
      }) do
    reached = reach([0], next(flow["edges"]))
    nodes = for {node, i} <- Enum.with_index(flow["nodes"]), i in reached, do: node
    made = for %{"kind" => "create", "class" => class} <- nodes, uniq: true, do: class

    with true <- Enum.all?(nodes, &(&1["kind"] in ~w(initial decision merge create throw final))),
         {:no, [class]} <- ending(flow, next(flow["edges"]), [0]),
         [^class] <- made do
      class
    else
      _ -> nil
    end
  end

  def only_throws(_method), do: nil

  # ---- The code that intercepts ----

  # The interceptors of a framework that let an exception pass, whatever it
  # is. Others may answer a call that fails, such as with a fallback.
  @passing_on ~w(audit caching lifecycle observability rate_limit security transaction validation)

  # What each interceptor does that may end a call otherwise than the called
  # method, by its id; none for one that does not:
  #
  #   * `{:ends, classes}`: it never returns and throws these;
  #   * `{:catches, ways}`: for each class that it catches where it goes on,
  #     how it ends then;
  #   * `:returns`: it always returns, whatever the call does;
  #   * `:unknown`: the map does not tell.
  defp codes(links, by_id) do
    for id <-
          links |> Enum.filter(&(&1.type == "intercepts")) |> Enum.map(& &1.from) |> Enum.uniq(),
        code = by_id[id] && code(by_id[id]),
        into: %{},
        do: {id, code}
  end

  defp code(%{attributes: %{"control_flow" => %{"truncated" => false} = flow} = attributes}),
    do: code(flow, attributes["steps"] || [])

  defp code(
         %{key: "aspect " <> _, attributes: %{"aspect" => %{"concerns" => concerns}}} = element
       ) do
    cond do
      Concurrent.async?(element) -> :returns
      concerns -- @passing_on == [] -> nil
      true -> :unknown
    end
  end

  defp code(_element), do: :unknown

  defp code(flow, steps) do
    next = next(flow["edges"] ++ (flow["returning"] || []))

    case ending(flow, next, [0 | Enum.map(flow["regions"], & &1["handler"])]) do
      {:no, classes} ->
        {:ends, classes}

      _ ->
        on = for %{"kind" => "proceed", "nodes" => nodes} <- steps, i <- nodes, do: i

        ways =
          for r <- flow["regions"],
              Enum.any?(on, &(&1 in r["nodes"])),
              end_ = ending(flow, next, [r["handler"]]),
              end_ != {:no, nil},
              do: {r["exception"], end_}

        if ways != [], do: {:catches, ways}
    end
  end

  # How the flow ends from some nodes on.
  @spec ending(map(), map(), [non_neg_integer()]) :: ending()
  defp ending(%{"nodes" => nodes} = flow, next, from) do
    reached = reach(from, next)
    kinds = for {node, i} <- Enum.with_index(nodes), i in reached, do: {i, node["kind"]}

    if Enum.any?(kinds, &(elem(&1, 1) == "return")),
      do: {:yes, nil},
      else: {:no, thrown(flow, for({i, "throw"} <- kinds, do: i))}
  end

  # The classes of what these nodes throw: of an object that is made right
  # before.
  defp thrown(_flow, []), do: nil

  defp thrown(%{"nodes" => nodes, "edges" => edges}, throws) do
    nodes = List.to_tuple(nodes)
    into = Enum.group_by(edges, & &1["to"], &elem(nodes, &1["from"]))
    made = for i <- throws, node <- Map.get(into, i, [nil]), do: node

    if Enum.all?(made, &match?(%{"kind" => "create", "class" => _}, &1)),
      do: made |> Enum.map(& &1["class"]) |> Enum.uniq() |> Enum.sort()
  end

  # ---- The calls ----

  defp context(by_id, links, codes, targets) do
    if Enum.any?(links, &(&1.type == "intercepts" and changes?(&1, codes[&1.from]))),
      do: changing(by_id, links, codes, targets)
  end

  defp changing(by_id, links, codes, targets) do
    index =
      Index.new(by_id, for(%{type: t} = l <- links, t in ["intercepts", "represents"], do: l))

    changing =
      for %Link{type: "intercepts"} = l <- links,
          changes?(l, codes[l.from]),
          id <- Index.places(index, l),
          into: MapSet.new(),
          do: id

    %{
      by_id: by_id,
      codes: codes,
      index: index,
      changing: changing,
      reached: CallTargets.reached(targets),
      passing: CallTargets.passing(targets)
    }
  end

  defp changes?(%Link{attributes: %{"proceeds" => "never"}}, _code), do: true
  defp changes?(_link, code), do: code != nil

  # The calls that aspects may change, by the caller, with how they end: by
  # the key of the called method. All that a caller waits for is there.
  defp callers(_links, waiting, nil), do: Map.new(waiting, &{&1, []})

  defp callers(links, waiting, ctx) do
    calls =
      for %Link{type: "calls", from: from, to: to} <- links,
          %Element{} = caller <- [ctx.by_id[from]],
          %Element{} = called <- [ctx.by_id[to]],
          methods = Map.get(ctx.reached, {from, to}, [to]),
          Enum.any?(methods, &(&1 in ctx.changing)) do
        {from, {called.key, &ends(methods, &1, caller, ctx.passing[{from, to}], ctx)}}
      end

    waiting
    |> Map.new(&{&1, []})
    |> Map.merge(Enum.group_by(calls, &elem(&1, 0), &elem(&1, 1)))
  end

  # How a call of the methods ends, and how it ended without aspects: each
  # as its own code ends if the call always throws, else with a return.
  defp ends(methods, throws?, caller, at, ctx) do
    ends =
      for id <- methods, method = ctx.by_id[id] do
        own = if throws?, do: {:no, own_thrown(method)}, else: {:yes, nil}
        {ends_one(method, own, caller, at, ctx), own}
      end

    {ends |> Enum.map(&elem(&1, 0)) |> joined(throws?),
     ends |> Enum.map(&elem(&1, 1)) |> joined(throws?)}
  end

  defp joined(ends, throws?) do
    classes = for {_, classes} <- ends, do: classes

    returns =
      case ends |> Enum.map(&elem(&1, 0)) |> Enum.uniq() do
        [returns] -> returns
        several -> if :yes in several and not throws?, do: :yes, else: :maybe
      end

    {returns, if(nil not in classes, do: classes |> Enum.concat() |> Enum.uniq())}
  end

  defp ends_one(method, own, caller, at, ctx) do
    {links, _place} =
      ctx.index
      |> Index.interceptors(method.id)
      |> Passing.through(at, caller.parent, method.parent)
      |> Index.runs()

    # From the inside out.
    links
    |> Enum.reverse()
    |> Enum.reduce(own, fn {link, _runs}, ending ->
      through(link, ctx.codes[link.from], ending, not SdmapReach.unsure?(link))
    end)
  end

  defp own_thrown(%{
         attributes: %{"control_flow" => %{"nodes" => nodes, "edges" => edges} = flow}
       }) do
    reached = reach([0], next(edges))
    thrown(flow, for({%{"kind" => "throw"}, i} <- Enum.with_index(nodes), i in reached, do: i))
  end

  defp own_thrown(_method), do: nil

  # How a call ends behind code that intercepts it, if it ended so inside.
  defp through(%Link{attributes: a}, code, inside, sure?) do
    case met(a["phase"] || "around", a["proceeds"], code, inside) do
      nil -> inside
      {:catches, ways} -> caught(ways, elem(inside, 1), inside, sure?)
      ending -> either(ending, inside, sure?)
    end
  end

  # What the code makes of it: another ending, what it catches, or nil.
  defp met("after_returning", _proceeds, _code, {:no, _}), do: nil
  defp met("after_throwing", _proceeds, _code, {:yes, _}), do: nil
  defp met("after_throwing", _proceeds, {:ends, thrown}, {returns, _}), do: {returns, thrown}
  defp met(_phase, _proceeds, {:ends, thrown}, _inside), do: {:no, thrown}
  defp met("around", _proceeds, {:catches, _} = code, {r, _}) when r != :yes, do: code
  defp met("around", _proceeds, :returns, _inside), do: {:yes, nil}
  defp met("around", _proceeds, :unknown, {:no, classes}), do: {:maybe, classes}
  # Code that never goes on, and returns, ends the call.
  defp met("around", "never", _code, _inside), do: {:yes, nil}
  defp met(_phase, _proceeds, _code, _inside), do: nil

  defp caught(ways, classes, {returns, _} = inside, sure?) do
    named = for {class, ending} <- ways, classes == [class], do: ending

    case {named, returns} do
      {[ending | _], :no} -> either(ending, inside, sure?)
      {[{:no, thrown} | _], :maybe} -> either({:maybe, thrown}, inside, sure?)
      {[_ | _], :maybe} -> inside
      {[], _} -> Enum.reduce(ways, inside, fn {_, ending}, all -> either(ending, all, false) end)
    end
  end

  defp either(ending, _other, true), do: ending
  defp either(ending, ending, false), do: ending

  defp either({one, thrown}, {other, classes}, false) do
    {if(one == other, do: one, else: :maybe),
     if(thrown && classes, do: Enum.uniq(classes ++ thrown))}
  end

  # ---- The listeners ----

  # What `changed` says of the callers, and how code goes on after events whose listeners
  # always throw.
  defp by_listeners(changed, links, codes, targets, by_id) do
    heard = links |> Enum.filter(&heard?/1) |> Enum.group_by(& &1.to, & &1.from)

    ends =
      for {_, listeners} <- heard, id <- listeners, never?(by_id[id]), into: %{}, do: {id, nil}

    if ends == %{} do
      changed
    else
      by_id =
        Enum.reduce(changed, by_id, fn {id, {flow, _, _}}, by_id -> with_flow(by_id, id, flow) end)

      ends = for {id, _} <- ends, never?(by_id[id]), into: %{}, do: {id, own_thrown(by_id[id])}

      targets = targets.()

      ctx =
        by_id
        |> changing(links, codes, targets)
        |> Map.merge(%{
          heard: heard,
          listens: for({contract, ids} <- heard, id <- ids, do: {id, contract}) |> grouped(),
          sends:
            for(
              %{type: "publishes", attributes: %{"nodes" => nodes}} = l <- links,
              is_map_key(heard, l.to) and not SdmapReach.unsure?(l),
              do: {l.to, {l.from, nodes}}
            )
            |> grouped(),
          calls:
            for(
              %{type: "calls", from: from, to: to} <- links,
              id <- Map.get(CallTargets.reached(targets), {from, to}, [to]),
              do: {id, {from, to}}
            )
            |> grouped()
        })

      {sent, ctx} = sent(Map.keys(ends), ends, ctx)
      thrown_on(sent, ends, changed, ctx)
    end
  end

  defp heard?(%{type: "listens"} = l),
    do: Concurrent.fails_sender?(l) and not SdmapReach.unsure?(l)

  defp heard?(_link), do: false

  defp grouped(pairs), do: Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))

  defp with_flow(by_id, id, flow),
    do: Map.update!(by_id, id, &put_in(&1.attributes["control_flow"], flow))

  defp never?(%{attributes: %{"control_flow" => %{"truncated" => false} = flow}}),
    do: match?({:no, _}, ending(flow, next(flow["edges"]), [0]))

  defp never?(_method), do: false

  # The nodes of senders that do not end since one of these listeners always throws, for each
  # event once. Another listener of the event may throw something else first.
  defp sent(ids, ends, ctx) do
    contracts =
      for id <- ids,
          contract <- Map.get(ctx.listens, id, []),
          is_map_key(ctx.sends, contract),
          {:no, classes} <- [ends_one(ctx.by_id[id], {:no, ends[id]}, %{parent: nil}, nil, ctx)],
          into: %{},
          do: {contract, if(match?([_], ctx.heard[contract]), do: classes)}

    sent =
      for {contract, classes} <- contracts,
          {from, nodes} <- ctx.sends[contract],
          do: {from, {:nodes, nodes, {:no, classes}}}

    {sent, %{ctx | sends: Map.drop(ctx.sends, Map.keys(contracts))}}
  end

  # The calls of these methods that do not always return, if nothing that they run does.
  defp called(ids, ends, ctx) do
    for {from, to} = call <- ids |> Enum.flat_map(&Map.get(ctx.calls, &1, [])) |> Enum.uniq(),
        methods = Map.get(ctx.reached, call, [to]),
        Enum.all?(methods, &is_map_key(ends, &1)),
        caller = ctx.by_id[from],
        ending =
          methods
          |> Enum.map(&ends_one(ctx.by_id[&1], {:no, ends[&1]}, caller, ctx.passing[call], ctx))
          |> joined(true),
        elem(ending, 0) != :yes,
        do: {from, {:calls, ctx.by_id[to].key, ending}}
  end

  # Changes the code that something is `thrown` in, then who calls it or hears its events, if
  # it does not return any more. Each method gets there once.
  defp thrown_on([], _ends, changed, _ctx), do: changed

  defp thrown_on(thrown, ends, changed, ctx) do
    now =
      for {id, at} <- grouped(thrown),
          not is_map_key(ends, id),
          {flow, _, _} = c <- [caller(ctx.by_id[id], calls_of(at), nodes_of(at))],
          do: {id, c, flow, at}

    ctx = %{
      ctx
      | by_id: Enum.reduce(now, ctx.by_id, fn {id, _, flow, _}, m -> with_flow(m, id, flow) end)
    }

    changed = Enum.into(now, changed, fn {id, c, _, _} -> {id, c} end)

    new =
      for {id, _, flow, at} <- now, never?(ctx.by_id[id]), into: %{}, do: {id, classes(flow, at)}

    ends = Map.merge(ends, new)

    called = called(Map.keys(new), ends, ctx)
    {sent, ctx} = sent(Map.keys(new), ends, ctx)
    thrown_on(called ++ sent, ends, changed, ctx)
  end

  defp calls_of(at),
    do: for({:calls, key, ending} <- at, do: {key, fn _ -> {ending, {:yes, nil}} end})

  defp nodes_of(at), do: for({:nodes, nodes, ending} <- at, i <- nodes, do: {i, ending})

  # What a method throws that ends where these are thrown, if nowhere else.
  defp classes(%{"nodes" => nodes, "edges" => edges}, at) do
    next = next(edges)
    keys = for {:calls, key, _} <- at, do: key
    known = for {:nodes, nodes, _} <- at, i <- nodes, do: i
    nodes = List.to_tuple(nodes)

    last = for i <- reach([0], next), not is_map_key(next, i), do: i
    thrown = Enum.map(at, fn {_, _, {_, classes}} -> classes end)

    if Enum.all?(last, &(&1 in known or elem(nodes, &1)["method"] in keys)) and nil not in thrown,
      do: thrown |> Enum.concat() |> Enum.uniq() |> Enum.sort()
  end

  # ---- The flow of a caller ----

  # The flow of a caller with the edges as its calls end, and of its nodes
  # those that nothing reaches in it and those that may run or not. `nil`
  # if nothing changes. `ends` has more nodes with how they end.
  defp caller(method, calls, ends \\ [])

  defp caller(%{attributes: %{"control_flow" => %{"truncated" => false} = flow}}, calls, ends) do
    {returning, flow} = Map.pop(flow, "returning", [])
    nodes = List.to_tuple(flow["nodes"])
    calls = Map.new(calls)

    throws =
      for %{"from" => i, "to" => to} <- flow["edges"],
          elem(nodes, i)["kind"] == "call" and elem(nodes, to)["kind"] == "throw",
          into: %{},
          do: {i, to}

    changed =
      for {%{"kind" => "call", "method" => key} = node, i} <- Enum.with_index(flow["nodes"]),
          node["lambda"] != true and is_map_key(calls, key),
          {ending, own} = calls[key].(is_map_key(throws, i)),
          ending != own,
          do: {i, ending}

    changed = changed ++ ends

    if changed != [] or returning != [], do: led(flow, returning, throws, changed)
  end

  defp caller(_method, _calls, _ends), do: nil

  defp led(flow, returning, throws, changed) do
    count = length(flow["nodes"])
    edges = Enum.reduce(changed, flow["edges"], &lead(&1, &2, flow, returning, throws))
    open = for {i, {returns, _}} <- changed, returns != :no, into: MapSet.new(), do: i
    waiting = for i <- Map.keys(throws), i not in open, into: MapSet.new(), do: i
    edges = edges ++ Enum.reject(returning, &(&1["from"] in waiting))

    may = reach([0], next(edges ++ handled(flow)))
    surely = surely(flow, edges, changed)
    before = reach([0], next(flow["edges"]))
    before_may = reach([0], next(flow["edges"] ++ handled(flow)))

    # What only a handler leads to may come at any time, as before, but
    # not what surely came before, and not what comes only now.
    possible =
      for i <- 0..(count - 1)//1,
          i not in surely,
          if(i in may,
            do: i in before or i not in before_may,
            else: i not in before_may and not Enum.empty?(open)
          ),
          into: MapSet.new(),
          do: i

    dead = for i <- 0..(count - 1)//1, i not in may, i not in possible, into: MapSet.new(), do: i

    edges =
      edges
      |> Enum.filter(&(&1["from"] in may))
      |> Enum.uniq()
      |> Enum.sort_by(&{&1["from"], &1["to"], &1["guard"] || ""})

    {%{flow | "edges" => edges}, dead, possible}
  end

  # The edges with those of one call as it ends. A call that may return or
  # not has the edges of one that returns, and the handlers round it.
  defp lead({i, {:no, classes}}, edges, flow, _returning, throws) do
    {from, more} =
      if is_map_key(throws, i), do: {throws[i], %{}}, else: {i, %{"guard" => "exception"}}

    to = for h <- handlers(flow, i, classes), do: Map.merge(%{"from" => from, "to" => h}, more)
    Enum.reject(edges, &(&1["from"] == from)) ++ to
  end

  defp lead({i, _ending}, edges, _flow, returning, throws) when is_map_key(throws, i),
    do: Enum.reject(edges, &(&1["from"] == i)) ++ Enum.filter(returning, &(&1["from"] == i))

  defp lead(_call, edges, _flow, _returning, _throws), do: edges

  # The nodes that the edges surely lead to: behind a call that may return
  # or not, only those where both ways meet.
  defp surely(flow, edges, changed) do
    next = next(edges)
    maybe = for {i, {:maybe, classes}} <- changed, into: %{}, do: {i, classes}
    surely = reach([0], Map.drop(next, Map.keys(maybe)))

    Enum.reduce(Enum.sort(maybe), surely, fn {i, classes}, surely ->
      case i in surely && handlers(flow, i, classes) do
        [_ | _] = handlers ->
          both = MapSet.intersection(reach(Map.get(next, i, []), next), reach(handlers, next))
          MapSet.union(surely, both)

        _ ->
          surely
      end
    end)
  end

  # The handlers round a node that may catch what is thrown there: the one
  # that names its class, else each up to the first that catches anything.
  defp handlers(flow, i, classes) do
    round = Enum.filter(flow["regions"], &(i in &1["nodes"]))

    case Enum.filter(round, &(classes == [&1["exception"]])) do
      [region | _] ->
        [region["handler"]]

      [] ->
        {some, rest} = Enum.split_while(round, &(&1["exception"] != "any"))
        for r <- some ++ Enum.take(rest, 1), uniq: true, do: r["handler"]
    end
  end

  defp handled(flow),
    do: for(r <- flow["regions"], i <- r["nodes"], do: %{"from" => i, "to" => r["handler"]})

  defp next(edges), do: Enum.group_by(edges, & &1["from"], & &1["to"])

  defp reach(from, next), do: reach(from, next, MapSet.new(from))
  defp reach([], _next, seen), do: seen

  defp reach([i | rest], next, seen) do
    new = for j <- Map.get(next, i, []), j not in seen, uniq: true, do: j
    reach(new ++ rest, next, Enum.into(new, seen))
  end

  # ---- The map ----

  defp corrected(elements, links, by_id, changed) do
    new =
      Map.new(changed, fn {id, {flow, _, _}} ->
        e = by_id[id]
        {id, %{e | attributes: %{e.attributes | "control_flow" => flow}}}
      end)

    elements = Enum.map(elements, fn %{id: id} = e -> Map.get(new, id, e) end)

    places =
      Map.new(changed, fn {id, {flow, _dead, _possible}} ->
        nodes = Enum.with_index(flow["nodes"])

        {id,
         %{
           key: Enum.group_by(nodes, fn {node, _} -> node["method"] end, &elem(&1, 1)),
           line: Enum.group_by(nodes, fn {node, _} -> node["line"] end, &elem(&1, 1))
         }}
      end)

    {links, gone} =
      Enum.flat_map_reduce(links, [], fn %{from: from} = l, gone ->
        case changed do
          %{^from => {_, dead, possible}} ->
            left = l |> at(places[from], by_id) |> link(l, dead, possible)
            {left, if(left == [], do: [l | gone], else: gone)}

          _ ->
            {[l], gone}
        end
      end)

    {elements, links, Map.values(new), gone}
  end

  # The nodes that a link stands for.
  defp at(%Link{type: "calls", to: to}, places, by_id), do: Map.get(places.key, by_id[to].key, [])

  defp at(%Link{attributes: %{"nodes" => nodes}}, _places, _by_id), do: nodes

  defp at(%Link{attributes: %{"lines" => lines}}, places, _by_id),
    do: Enum.flat_map(lines, &Map.get(places.line, &1, []))

  defp at(_link, _places, _by_id), do: []

  defp link(at, l, dead, possible) do
    cond do
      at == [] or Enum.any?(at, &(&1 not in dead and &1 not in possible)) -> [l]
      Enum.all?(at, &(&1 in dead)) -> []
      true -> [%{l | attributes: Map.put(l.attributes, "runs", "possible")}]
    end
  end
end
