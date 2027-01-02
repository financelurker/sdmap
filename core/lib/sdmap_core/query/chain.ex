# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Chain do
  @moduledoc """
  The steps of a chain, depth first, as `SdmapCore.Query.chain/4` gives
  them without the option `abstract`, for the index
  (`SdmapCore.Query`) and for a list of elements
  (`SdmapCore.Query.Scan`).

  Code that intercepts a step and goes on to it is there twice if it does
  something afterwards: before the step with what it does until then, and
  behind the step, marked `resumed`, with the rest. A step that leads
  deeper than asked for is marked `cut`.

  The chain follows the whole map; a view only says what of it is shown (`shown`). It goes
  on through code that is hidden: what that code does stands where the shown code runs it
  (`via`, with the `lines` and `nodes` of that place), marked `hidden` unless it is a part of the
  shown code itself, such as a lambda. What the shown code does on several such ways is one
  step: possible only if it is so on each.
  An element that is not part of the view at all (`:no`) ends the chain without a word.
  """

  alias SdmapCore.Query.{Aspects, Steps}
  alias SdmapReach.{Blocks, Concurrent, EachElement, Flow, MethodRun, Words}
  alias SdmapSdk.{Element, Link}

  @typedoc """
  How the chain reads the map: `out` what an element does in an
  application (`t:SdmapCore.Query.Aspects.out/0`), `behind` the
  application the chain is in where a link of an element leads to another,
  `ends?` whether a contract ends it, `sure` the methods that a dispatched call reaches for
  sure, and `shown` what the view shows of an element (`t:shown/0`).
  """
  @type access :: %{
          out: (Element.t(), SdmapReach.home() -> Aspects.out()),
          behind: (Element.t(), Link.t(), Element.t(), SdmapReach.home() -> SdmapReach.home()),
          ends?: (Element.t() -> boolean()),
          sure: (Link.t(), SdmapReach.home() -> [String.t()]),
          shown: (Element.t() -> shown())
        }

  @typedoc """
  What a view shows of an element: it itself (`:yes`), only what it does (`:hidden`), the same
  as a `:part` of the code that runs it, or nothing (`:no`).
  """
  @type shown :: :yes | :hidden | :part | :no

  @doc """
  The option `shown` of `SdmapCore.Query.chain/4`, or that all is shown. `itself` gives the
  id of the function that an element stands for.
  """
  @spec shown(keyword(), (String.t() -> String.t())) :: (Element.t() -> shown())
  def shown(opts, itself) do
    case Keyword.get(opts, :shown) do
      nil -> fn _element -> :yes end
      shown -> fn element -> shown.(%{element | id: itself.(element.id)}) end
    end
  end

  @doc "The steps from `start` in the application `home`, at most `max` deep."
  @spec steps(Element.t(), SdmapReach.home(), access(), pos_integer() | :all) ::
          [SdmapCore.Query.step()]
  def steps(start, home, access, max) do
    at = %{
      element: start,
      via: start,
      key: {home, start.id},
      node: nil,
      part: true,
      through: [],
      home: home,
      depth: 1,
      max: max,
      access: access,
      start: true,
      way: {[], false}
    }

    {steps, rest, expanded} = expand(at, %{{home, start.id} => true})
    {behind, expanded} = resume(rest, expanded)

    for %{ways: {key, step_key}} = step <- steps ++ behind do
      %{
        step
        | ways: {key, Enum.reverse(expanded[step_key]), Map.get(expanded, {:hidden, key}, %{})}
      }
    end
  end

  @doc """
  A page of steps with when the code of `via` takes each (`condition`, see
  `SdmapReach.MethodRun.condition/3`), and whether again and again each time it runs
  (`repeated`), where its control flow tells. `element` gives an element by its id, with its
  control flow, which the steps need not have before, and `link` a link as the map has it.
  The steps of an abstract chain have that already.
  """
  @spec timed(page, keyword(), {(String.t() -> Element.t() | nil), (Link.t() -> Link.t())}) ::
          page
        when page: SdmapCore.Query.page(SdmapCore.Query.step())
  def timed(page, opts, full),
    do: if(opts[:abstract], do: page, else: Map.update!(page, :items, &timed(&1, full)))

  defp timed(steps, {element, link} = full) do
    hidden =
      for {key, nodes} <- Map.new(steps, fn %{ways: {key, _edges, nodes}} -> {key, nodes} end),
          do: {key, for({node, edges} <- nodes, do: {node, whole(edges, full)})}

    steps =
      for %{ways: {key, edges, _nodes}} = step <- steps do
        [via, to] = for e <- [step.via, step.element], do: element.(e.id)
        ways = {key, whole(edges, full)}
        %{step | link: link.(step.link), via: via, element: to, ways: ways}
      end

    reads = reads(steps, hidden)
    at = &at_nodes(&1.link, &1.code, reads, element)
    ways = Map.new(hidden, fn {key, nodes} -> {key, ways(nodes, at, element)} end)

    placed =
      for %{ways: {key, edges}} = step <- steps,
          do: step |> Map.delete(:ways) |> placed(edges, ways[key], reads[step.via.id], at)

    repeated =
      placed
      |> Enum.group_by(fn {step, _, _} -> step.via.id end)
      |> Map.new(fn {id, [{%{via: via}, _, _} | _] = all} ->
        {id, repeated(via, Enum.flat_map(all, &elem(&1, 1)))}
      end)

    for {step, nodes, condition} <- placed do
      again? = nodes != [] and Enum.all?(nodes, &(&1 in repeated[step.via.id]))
      Map.merge(step, %{condition: condition, repeated: again?})
    end
  end

  # Each code with a control flow in the steps and the hidden code behind them, read once.
  defp reads(steps, hidden) do
    inside = for {_key, nodes} <- hidden, {_node, edges} <- nodes, e <- edges, do: e.code
    own = for %{via: via, ways: {_, edges}} <- steps, code <- [via | codes(edges)], do: code

    for %Element{attributes: %{"control_flow" => %{}}} = code <- own ++ inside, reduce: %{} do
      reads -> Map.put_new_lazy(reads, code.id, fn -> MethodRun.read(code) end)
    end
  end

  defp whole(edges, {element, link}),
    do: for(e <- edges, do: %{e | link: link.(e.link), code: element.(e.code.id)})

  defp codes(edges), do: for(e <- edges, do: e.code)

  # By the place in hidden code, the ways there from the shown code, by what that does first:
  # all of them, those on which no hidden code has a condition, those that surely lead there,
  # and those through parts of the shown code only.
  defp ways(hidden, _at, _element) when hidden == [],
    do: %{all: %{}, always: %{}, sure: %{}, own: %{}}

  defp ways(hidden, at, element) do
    %{
      all: reached(hidden, fn _edge -> true end),
      always: reached(hidden, &(&1.from == nil or not conditional?(&1, at))),
      sure: reached(hidden, &(not &1.possible or settled?(&1, element))),
      own: reached(hidden, &(&1.from == nil or &1.part))
    }
  end

  defp reached(hidden, passes?) do
    edges = for {node, edges} <- hidden, e <- edges, passes?.(e), do: {e, node}
    onward = Enum.group_by(edges, fn {e, _node} -> e.from end, &elem(&1, 1))

    for {%{from: nil} = first, node} <- edges, to <- below([node], onward, %{}), reduce: %{} do
      reached -> Map.update(reached, to, [first], &[first | &1])
    end
  end

  defp below([], _onward, seen), do: Map.keys(seen)

  defp below([node | nodes], onward, seen) when is_map_key(seen, node),
    do: below(nodes, onward, seen)

  defp below([node | nodes], onward, seen),
    do: below(Map.get(onward, node, []) ++ nodes, onward, Map.put(seen, node, true))

  # What code runs for the elements of a chain is under that condition, not only possible.
  defp settled?(%{link: link, code: code, open: false}, element) do
    with %Element{key: key} <- element.(link.to),
         do: EachElement.settled(code.attributes, [link], %{link.to => key}) != []
  end

  defp settled?(_edge, _element), do: false

  defp conditional?(%{link: %Link{type: "intercepts"}}, _at), do: false
  defp conditional?(edge, at), do: edge |> at.() |> elem(1) |> is_list()

  # A step with its nodes in the shown code, and when that gets there.
  defp placed(step, [%{from: nil} = edge], _ways, _read, at) do
    {nodes, condition} = at.(edge)
    {step, nodes, condition}
  end

  # Behind hidden code, the conditions there are not those of the shown code.
  defp placed(%{via: via} = step, edges, ways, read, at) do
    nodes = edges |> firsts(ways.all) |> nodes(at)

    always =
      edges
      |> Enum.filter(&(&1.from == nil or not conditional?(&1, at)))
      |> firsts(ways.always)

    sure = Enum.filter(edges, &(firsts([&1], ways.sure) != []))
    edge = Enum.find(sure, &(not Link.possible?(&1.link))) || hd(sure ++ edges)
    own = edges |> Enum.filter(& &1.part) |> firsts(ways.own)
    link = edge.link |> at_place(via, nodes) |> possible(sure == [])

    {%{step | link: link, dispatch: edge.dispatch, hidden: own == []}, nodes,
     condition(read, nodes, always != [] && nodes(always, at))}
  end

  # What the shown code does first on these ways to get to where each of `edges` starts.
  defp firsts(edges, ways) do
    Enum.flat_map(edges, fn
      %{from: nil} = edge -> [edge]
      %{from: node} -> Map.get(ways, node, [])
    end)
  end

  # When the shown code gets to one of `nodes`, of which only `always` lead on without a
  # condition of hidden code (`false`: no way does).
  defp condition(read, nodes, always) do
    condition = if read, do: MethodRun.condition(read, nodes)

    cond do
      always == nodes -> condition
      always not in [false, []] and MethodRun.condition(read, always) == :always -> :always
      true -> (List.wrap(condition) -- [:always]) ++ ["if hidden code gets there"]
    end
  end

  defp nodes(edges, at),
    do: edges |> Enum.flat_map(&elem(at.(&1), 0)) |> Enum.uniq() |> Enum.sort()

  # The link as one of the shown code: at the place where that runs the hidden code.
  defp at_place(link, via, nodes) do
    lines = via.attributes |> get_in(["control_flow", "nodes"]) |> lines(nodes)

    own =
      for {key, [_ | _] = at} <- [{"lines", lines}, {"nodes", nodes}], into: %{}, do: {key, at}

    attributes = link.attributes |> Map.drop(["lines", "nodes"]) |> Map.merge(own)
    %{link | from: via.id, attributes: attributes}
  end

  defp lines(all, [_ | _] = nodes) when is_list(all) do
    all = List.to_tuple(all)
    for(n <- nodes, line = elem(all, n)["line"], do: line) |> Enum.uniq() |> Enum.sort()
  end

  defp lines(_all, _nodes), do: []

  defp possible(link, false), do: link

  defp possible(link, true),
    do: %{link | attributes: Map.put(link.attributes, "runs", "possible")}

  defp at_nodes(link, code, reads, element) do
    case reads[code.id] do
      nil -> {[], nil}
      read -> at_nodes(link, code, read, element, link.type)
    end
  end

  defp at_nodes(link, _code, read, element, "calls") do
    nodes =
      with nil <- link.attributes["nodes"],
           %{key: key} <- element.(link.to) do
        Flow.calls_to(read.flow, key)
      else
        nil -> []
        nodes -> nodes
      end

    surely? = Aspects.runs(link) == :always and not Aspects.conditional?(link)
    {nodes, MethodRun.condition(read, nodes, surely?)}
  end

  defp at_nodes(link, code, read, _element, type) do
    if match?({_, :out}, SdmapSpec.Contract.realization_links()[type]) or type == "reads",
      do: MethodRun.use(read, link, code),
      else: {[], nil}
  end

  defp repeated(_via, []), do: MapSet.new()

  defp repeated(via, nodes),
    do: (Blocks.of(via, Enum.uniq(nodes)) || []) |> Blocks.repeated() |> MapSet.new()

  # The steps below an element up to where it goes on to what it
  # intercepts, what is left behind that (for `resume/2`), and what was
  # expanded so far: each element with the application, and by what the shown code
  # does in which ways (`edge/3`): the step, or the place in hidden code.
  defp expand(at, expanded) do
    trees =
      Enum.flat_map(at.access.out.(at.element, at.home), fn
        :proceed -> [:proceed]
        {_link, trees} -> trees
      end)

    walk(trees, at, [], expanded)
  end

  defp walk([], _at, done, expanded), do: {joined(done), nil, expanded}

  defp walk([:proceed | trees], at, done, expanded),
    do: {joined(done), %{trees: trees, at: at, within: nil}, expanded}

  defp walk([{_, _, _, :proceed} = tree | trees], at, done, expanded) do
    {step, below, rest, expanded} = step(tree, at, expanded)
    within = if rest, do: {step, rest}
    {joined([step ++ below | done]), %{trees: trees, at: at, within: within}, expanded}
  end

  defp walk([{_, _, _, inner} = tree | trees], at, done, expanded) do
    {step, below, rest, expanded} = step(tree, at, expanded)
    {inside, nil, expanded} = walk(inner, at, [], expanded)
    {behind, expanded} = resumed({step, rest}, expanded)
    walk(trees, at, [behind, inside, step ++ below | done], expanded)
  end

  defp joined(done), do: done |> Enum.reverse() |> Enum.concat()

  # What code does behind the place where it goes on.
  defp resume(nil, expanded), do: {[], expanded}

  defp resume(%{trees: trees, at: at, within: within}, expanded) do
    {inside, expanded} = resumed(within, expanded)
    {steps, nil, expanded} = walk(trees, at, [], expanded)
    {inside ++ steps, expanded}
  end

  defp resumed(nil, expanded), do: {[], expanded}

  defp resumed({step, rest}, expanded) do
    case resume(rest, expanded) do
      {[], expanded} -> {[], expanded}
      {steps, expanded} -> {for(s <- step, do: %{s | resumed: true}) ++ steps, expanded}
    end
  end

  # The step (none where the view does not show it), what follows it, what is left for
  # `resume/2`, and what was expanded.
  defp step({link, target, dispatch, _inner} = tree, at, expanded) do
    goes_on? = Aspects.runs(link) != :never and (at.start or not Steps.chosen?(link))
    way = Concurrent.along(at.way, link)

    at = %{at | home: at.access.behind.(at.element, link, target, at.home), way: way}

    case at.access.shown.(target) do
      :no -> {[], [], nil, expanded}
      :yes -> shown(tree, at, goes_on?, expanded)
      _hidden when not goes_on? -> {[], [], nil, expanded}
      kind -> hidden({link, target, dispatch}, kind == :part, at, expanded)
    end
  end

  # What hidden code does stands where the shown code runs it, once for each time it happens.
  defp hidden({link, target, dispatch}, part?, at, expanded) do
    node = {target.id, at.home, at.way}
    open = dispatch and target.id not in at.access.sure.(link, at.home)
    possible = open or Aspects.runs(link) == :possible
    edge = %{edge(link, dispatch, at) | open: open, possible: possible}
    known = Map.get(expanded, {:hidden, at.key}, %{})
    nodes = Map.update(known, node, [edge], &[edge | &1])
    expanded = Map.put(expanded, {:hidden, at.key}, nodes)

    if is_map_key(known, node) do
      {[], [], nil, expanded}
    else
      through = if Words.arrives(link) == [], do: at.through, else: [link | at.through]
      inside = %{at | element: target, node: node, part: part?, through: through}
      {steps, rest, expanded} = expand(%{inside | start: contract?(at.element)}, expanded)
      {[], steps, rest, expanded}
    end
  end

  # A step of the code `code`, which is at the place `from` in hidden code (`nil` in the shown
  # code), and for a place whether it only possibly leads there, as another method may run
  # instead (`open`) or for what its link says.
  defp edge(link, dispatch, at) do
    %{
      link: link,
      code: at.element,
      from: at.node,
      part: at.part,
      dispatch: dispatch,
      open: false,
      possible: false
    }
  end

  defp shown({link, target, dispatch, _inner}, at, goes_on?, expanded) do
    edge = edge(link, dispatch, at)
    key = {at.key, link.type, link.to, target.id, at.home, at.way}

    case expanded do
      %{^key => [%{from: nil}]} when edge.from == nil ->
        key = {key, map_size(expanded)}
        step({edge, key}, target, at, goes_on?, Map.put(expanded, key, [edge]))

      # The same once more, by another way through hidden code.
      %{^key => edges} ->
        {[], [], nil, Map.put(expanded, key, [edge | edges])}

      _ ->
        step({edge, key}, target, at, goes_on?, Map.put(expanded, key, [edge]))
    end
  end

  defp step({edge, key}, target, at, goes_on?, expanded) do
    ends = contract?(target) and (edge.link.type == "reads" or at.access.ends?.(target))
    seen = goes_on? and is_map_key(expanded, {at.home, target.id})

    step = %{
      depth: at.depth,
      link: edge.link,
      via: at.via,
      element: target,
      seen: seen,
      ends: ends,
      dispatch: edge.dispatch,
      resumed: false,
      cut: false,
      hidden: false,
      condition: nil,
      repeated: false,
      later: elem(at.way, 0),
      through: Enum.reverse(at.through),
      ways: {at.key, key}
    }

    if seen or ends or not goes_on?,
      do: {[step], [], nil, expanded},
      else: follow(step, at, expanded)
  end

  defp contract?(element), do: SdmapSpec.Contract.concept(element.type) != nil

  # Not expanded where the depth ends: a shorter way to it may still show what follows.
  defp follow(%{element: target} = step, %{depth: max, max: max} = at, expanded) do
    case leads_on([{target, at.home}], at.access, Map.get(expanded, :nothing_more, %{})) do
      true -> {[%{step | cut: true}], [], nil, expanded}
      nothing -> {[step], [], nil, Map.put(expanded, :nothing_more, nothing)}
    end
  end

  defp follow(%{element: target} = step, at, expanded) do
    below = %{
      at
      | element: target,
        via: target,
        key: {at.home, target.id},
        node: nil,
        part: true,
        through: [],
        depth: at.depth + 1,
        start: contract?(at.element)
    }

    {steps, rest, expanded} = expand(below, Map.put(expanded, {at.home, target.id}, true))
    {[step], steps, rest, expanded}
  end

  # Whether the view shows something that one of these leads to, also through hidden code: `true`,
  # or all that leads to nothing shown, with what was found so before (`seen`).
  defp leads_on([], _access, seen), do: seen

  defp leads_on([at | rest], access, seen) when is_map_key(seen, at),
    do: leads_on(rest, access, seen)

  defp leads_on([{element, home} = at | rest], access, seen) do
    targets =
      for {link, [_ | _] = trees} <- access.out.(element, home), {_, target, _, _} <- trees do
        {access.shown.(target), {target, access.behind.(element, link, target, home)}}
      end

    hidden = for {shown, at} when shown in [:hidden, :part] <- targets, do: at

    List.keymember?(targets, :yes, 0) or
      leads_on(hidden ++ rest, access, Map.put(seen, at, true))
  end
end
