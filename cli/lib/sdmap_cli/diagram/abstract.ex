# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Diagram.Abstract do
  @moduledoc """
  The sequence diagram of a view with abstractions: the chain of
  `sdmap query chain` in that view (`SdmapCore.Query.Abstract`) drawn as a
  Mermaid `sequenceDiagram`.

  Lifelines are what the view shows, in the order they first take part: the beans whose methods offer and use
  contracts, the channels messages go through, the tables and other stored
  contracts that are read and written, and for a request that no source of
  the map serves, the service it goes to, "outside the map". Messages are
  the uses of contracts, in the order of the code:

    * a request goes from the bean to the bean that serves it, which
      answers after its own uses (a dashed arrow back);
    * a message goes to its channel, and from there to each listener:
      asynchronously (an open arrow), but synchronously to a listener whose
      `listens` link has `synchronous: true` (such as a Spring event
      listener), and then also to the channel; a listener that does not run
      just as the message comes says when it does (`after commit`), and stands
      where the transaction of the sender ends (`SdmapReach.Transaction`);
    * reading, writing or requiring a stored contract goes to it, also
      where a method further in does it.

  The uses of each method, also of one further in, stand in the blocks of
  its control flow (`SdmapReach.Blocks`): `opt` and `alt` for what runs
  under conditions, `loop` for what is repeated, `critical` for what an
  exception may stop, with an `option` for each `catch`, and `break` where
  a method ends or a loop is left early, with a note saying which. A use
  whose condition the map cannot tell stands in `opt condition unknown`.
  What a method does is drawn at each of its calls if it is short, else
  only at the first. The calls that reach no contract are notes over the
  bean, each named once: before the block of the use they come before, the
  others at the end.

  What a method starts in parallel stands in a `par` block with what the
  method does meanwhile, up to where it waits for it, as in
  `SdmapUml.Sequence`.

  What intercepts a step (an `intercepts` step of the chain, see the
  specification's "Cross-cutting behaviour") stands as `SdmapUml.Aspects`
  places it, from the outside in: code whose flow the map knows is a note with
  its uses before or after the step; code round the step has a `rect` with the
  note round them. Anything else is a note before the step: `also:
  Transactions`.

  Names are written as entity codes (`SdmapUml.Mermaid.escape/1`). The
  result depends only on the steps, which are sorted.
  """

  alias SdmapCli.Query.Impact
  alias SdmapCore.Query.Aspects, as: Runs
  alias SdmapReach.{Blocks, Concurrent, Flow, MethodRun, Transaction, Words}
  alias SdmapSdk.Element
  alias SdmapUml.{Aspects, Choices, Frames, Mermaid, Names, Sequence, Signature}

  # Up to this many lines, what a method does is drawn at each of its calls.
  @repeated 5

  @typedoc "A step of the abstract chain, as `SdmapCore.Query.chain/4` gives it with `abstract`."
  @type step :: map()

  @doc """
  The diagram from `start` (a contract or a method, shown in the view as
  `shown`), for `steps`: at most as many as a diagram has messages
  (`SdmapUml.Sequence.max_messages/0`), and fewer if Mermaid does not draw
  as much text; a note says if some are left out. `gaps` are more notes: what
  the map does not know of the code that the diagram does not show.
  """
  @spec mermaid(Element.t(), Element.t(), [step()], [String.t()]) :: String.t()
  def mermaid(start, shown, steps, gaps),
    do: fitting({start, shown, gaps}, steps, Sequence.max_messages())

  defp fitting({start, shown, gaps} = view, steps, max) do
    {shorter, left} = Enum.split(steps, max)
    # A step into another map says something only with what follows there.
    {cut, back} = shorter |> Enum.reverse() |> Enum.split_while(&(left != [] and heads?(&1)))
    text = drawn(start, shown, Enum.reverse(back), cut != [] or left != [], gaps)
    size = byte_size(text)
    fewer = min(div(max * Mermaid.max_text(), size), div(length(shorter) * 9, 10))

    if size > Mermaid.max_text() and fewer > 0, do: fitting(view, steps, fewer), else: text
  end

  defp heads?(step), do: is_map_key(step, :crossing) or is_map_key(step, :one_of)

  defp drawn(start, shown, steps, cut?, gaps) do
    tree = steps |> tree(1) |> attach()
    home = Enum.find_value(steps, &Map.get(&1, :map))

    state = %{
      lifelines: [],
      ids: %{},
      noted: MapSet.new(),
      drawn: %{},
      home: home,
      entered: entered(steps),
      within: nil,
      left: nil
    }

    {caller, state} = lifeline(state, :caller, "Caller")

    {lines, state} =
      if contract?(start) do
        Enum.flat_map_reduce(tree, state, fn {offer, uses}, state ->
          {to, state} = shown_lifeline(state, offer)
          state = %{state | within: Transaction.entered(offer.link)}
          {inner, state} = in_scope(offer.scope, nil, state, &uses(uses, to, &1, offer))
          sent = message(caller, to, "->>", start.name)
          framed(offer, caller, [sent | end_note(offer, to)] ++ inner, state)
        end)
      else
        {to, state} = shown_lifeline(state, %{shown: shown, map: home})
        {inner, state} = uses(tree, to, state, %{element: start, calls: []})
        {[message(caller, to, "->>", Signature.label(start)) | inner], state}
      end

    more = if cut?, do: ["  Note over #{caller}: more steps not shown"], else: []

    gaps = for gap <- gaps, do: note(caller, gap)

    Enum.join(
      ["sequenceDiagram" | participants(state)] ++ lines ++ more ++ gaps,
      "\n"
    ) <> "\n"
  end

  # The steps as a tree: each step with the steps below it.
  defp tree(steps, depth) do
    steps
    |> Enum.chunk_while(
      [],
      fn
        %{depth: ^depth} = step, [] -> {:cont, [step]}
        %{depth: ^depth} = step, acc -> {:cont, Enum.reverse(acc), [step]}
        step, acc -> {:cont, [step | acc]}
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, Enum.reverse(acc), []}
      end
    )
    |> Enum.map(fn [step | below] -> {step, tree(below, depth + 1)} end)
  end

  ## Cross-cutting behaviour

  # The steps that intercept go to the step they run
  # round, with the uses below them: the step after them, or the step
  # before them if they run after it.
  defp attach(nodes) do
    {acc, _pending} =
      Enum.reduce(nodes, {[], []}, fn
        {%{link: %{type: "intercepts"}} = step, below}, state ->
          intercepting({step, attach(below)}, state)

        {step, below}, {acc, pending} ->
          {[{step, attach(below), pending} | acc], []}
      end)

    for {step, below, round} <- Enum.reverse(acc) do
      scope = Transaction.scope(for {%{link: link, element: code}, _} <- round, do: {link, code})
      {Map.merge(step, %{frames: frames(Enum.reverse(round)), scope: scope}), below}
    end
  end

  # Code that runs after a step joins the step before it; other code waits
  # for the step after it.
  defp intercepting({%{link: link}, _} = code, {[{last, uses, round} | rest] = acc, []}) do
    if before?(link),
      do: {acc, [code]},
      else: {[{last, uses, [code | round]} | rest], []}
  end

  defp intercepting(code, {acc, pending}), do: {acc, [code | pending]}

  # What runs round code is where that code is (`SdmapCore.Query.Aspects`).
  defp before?(%{attributes: %{"round" => [_code, behind?]}}), do: not behind?
  defp before?(link), do: Aspects.before?(link)

  defp frames([]), do: {{[], nil}, %{}}

  defp frames(intercepting) do
    below = Map.new(intercepting, fn {step, below} -> {step.link, below} end)

    by_id =
      for {%{element: code} = step, _} <- intercepting, reduce: %{} do
        by_id ->
          class = Map.get(step, :shown, code)
          by_id = Map.put(by_id, code.id, code)
          if class.id == code.id, do: by_id, else: Map.put(by_id, code.parent, class)
      end

    # What runs round each code, by its id; round the step itself, by nil.
    round =
      Enum.group_by(
        intercepting,
        fn {%{link: link}, _} -> with [code, _] <- link.attributes["round"], do: code end,
        fn {%{link: link}, _} -> link end
      )

    {round |> Map.get(nil, []) |> Enum.map(&entry(&1, round, by_id)) |> Aspects.placed(), below}
  end

  defp entry(link, round, by_id), do: link |> nested(round) |> Aspects.entry(by_id)

  # Two that intercept each other stand round each other once.
  defp nested(%{from: code} = link, round) do
    {here, round} = Map.pop(round, code, [])
    {link, Enum.map(here, &nested(&1, round))}
  end

  # Lines with what stands round a step.
  defp framed(%{frames: {placed, below}}, from, lines, state) do
    {lines, state} = around(placed, below, from, lines, state)
    {List.flatten(lines), state}
  end

  defp framed(_step, _from, lines, state), do: {lines, state}

  # From the inside out; code that intercepts has what runs round it, too.
  defp around({entries, also}, below, from, lines, state) do
    lines = if also, do: [note(from, also) | lines], else: lines

    entries
    |> Enum.reverse()
    |> Enum.reduce({lines, state}, fn %{link: link} = entry, {lines, state} ->
      said = [entry.label, Aspects.note(entry)] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")
      {uses, state} = uses(below[link], from, state)
      code = [note(from, said) | uses]
      {code, state} = around(Aspects.placed(entry.round), below, from, code, state)

      case entry.side do
        :before -> {[code, lines], state}
        :after -> {[lines, code], state}
        :round -> {["  rect rgba(127, 127, 127, 0.12)", code, lines, "  end"], state}
      end
    end)
  end

  ## Uses of a bean

  @no_method %{element: %{id: nil, attributes: %{}}, calls: []}

  # The uses of a method, with the calls that reach no contract.
  defp uses(uses, from, state, %{element: method, calls: calls} \\ @no_method) do
    concurrent = Concurrent.read(method.attributes["control_flow"])
    outer = state.noted

    {lines, state} =
      uses
      |> Enum.map(fn {use, below} ->
        choices = Choices.by_node(use.link.attributes)
        %{use: use, below: below, path: use.path, node: nil, choices: choices}
      end)
      |> places()
      |> in_order(concurrent)
      |> arranged(
        {from, false},
        %{state | noted: MapSet.new()},
        &noted(calls_before(&1), from, &2)
      )

    {rest, state} = noted(calls, from, state)
    {lines ++ rest, %{state | noted: outer}}
  end

  # The calls that no note of the method names yet.
  defp noted(names, from, state) do
    fresh = names |> Enum.uniq() |> Enum.reject(&MapSet.member?(state.noted, &1))
    state = %{state | noted: Enum.into(fresh, state.noted)}
    {if(fresh == [], do: [], else: [note(from, Enum.join(fresh, ", "))]), state}
  end

  defp note(at, text), do: "  Note over #{at}: #{Mermaid.escape_lines(text)}"

  # Each use at each place where its method goes on to it, in the order of
  # the code; one without a place stays behind the use before it.
  defp places(uses) do
    {places, _last} =
      Enum.flat_map_reduce(uses, 0, fn %{path: [%{nodes: nodes} | _]} = use, last ->
        case nodes do
          [] -> {[{last, use}], last}
          [first | _] -> {for(i <- nodes, do: {i, %{use | node: i}}), first}
        end
      end)

    places |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))
  end

  # The uses at places of one method as it runs.
  defp in_order(places, concurrent) do
    method = with [%{path: [%{method: method} | _]} | _] <- places, do: method
    steps = for p <- places, do: {p.node, p.use.parallel, {p.node, {p.use.link, p.path}, p}}
    MethodRun.arrange(if(places != [], do: method), concurrent, steps)
  end

  # `before` gives the lines before each outermost block of what runs one after another.
  defp arranged(parts, {from, parallel?} = at, state, before) do
    context = context(parts, from, parallel?)

    Enum.flat_map_reduce(parts, state, fn
      {:parallel, parts}, state ->
        parallel(parts, from, state, before)

      {note, places}, state when note in [:waits, :starts] ->
        names = places |> Enum.map(& &1.use.element.name) |> Enum.uniq()
        {[note(from, Sequence.note(note, names))], state}

      part, state ->
        part
        |> blocks(at)
        |> Enum.flat_map_reduce(state, fn block, state ->
          {note, state} = before.(uses_in(block, context), state)
          {lines, state} = block(block, context, state)
          {note ++ lines, state}
        end)
    end)
  end

  defp calls_before(places), do: Enum.flat_map(places, & &1.use.after)

  defp parallel([{:task, parts}], from, state, before),
    do: in_scope(:none, nil, state, &arranged(parts, {from, true}, &1, before))

  defp parallel(branches, from, state, before) do
    {lines, state} =
      branches
      |> Enum.with_index()
      |> Enum.flat_map_reduce(state, fn {{kind, parts}, i}, state ->
        scope = if kind != :rest, do: :none
        draw = &arranged(parts, {from, kind != :rest}, &1, before)
        {lines, state} = in_scope(scope, nil, state, draw)
        {[Sequence.part(kind, i) | Frames.indent(lines)], state}
      end)

    {lines ++ ["  end"], state}
  end

  ## The blocks of a method

  # What the blocks of `parts` read: the places at each node, and their method.
  defp context(parts, from, parallel?) do
    at =
      for {:blocks, _, at} <- parts,
          {i, places} <- at,
          into: %{},
          do: {i, beside(places, parallel?)}

    places =
      Enum.flat_map(parts, fn
        {:blocks, _blocks, at} -> at |> Map.values() |> Enum.concat()
        {kind, places} when kind in [:row, :jumps, :apart] -> places
        _beside -> []
      end)

    method = with [%{path: [%{method: method} | _]} | _] <- places, do: method

    at_call =
      for %{path: [_]} = place <- places, c <- Map.get(place.choices, place.node, []), do: c

    %{from: from, method: method, at: at, made: places != [] && Choices.made(method, at_call)}
  end

  defp beside(places, parallel?), do: Enum.map(places, &put_in(&1.use.parallel, parallel?))

  # The uses that no block has, those under one condition together.
  defp blocks({:blocks, blocks, _at}, _place), do: blocks

  defp blocks({_row, places}, {_from, parallel?}) do
    for group <- places |> beside(parallel?) |> Enum.chunk_by(&hd(&1.path).condition),
        do: {:apart, group}
  end

  defp uses_in({:apart, places}, _context), do: places
  defp uses_in(block, context), do: [block] |> Blocks.nodes() |> Enum.flat_map(&context.at[&1])

  defp block({:apart, [%{path: [place | _]} | _] = places}, context, state) do
    {lines, state} = at_node(places, context, state)
    {under(place.condition, lines), state}
  end

  defp block(block, context, state) do
    Frames.lines([block], context.method, context.from, state, fn i, state ->
      at_node(context.at[i], context, state)
    end)
  end

  # What stands at one node: the uses of the method itself, and those of
  # each method it calls there.
  defp at_node(places, context, state) do
    places
    |> Enum.map(fn %{path: [at | path]} = place ->
      scope = at[:scope] || if(match?(%{method: nil}, at), do: place[:scope])
      place |> Map.put(:path, path) |> Map.put(:scope, scope)
    end)
    |> Enum.chunk_by(fn
      %{path: [%{method: nil, condition: condition} | _]} -> {:may, condition}
      %{path: [%{method: method} | _]} -> method.id
      %{path: []} -> nil
    end)
    |> Enum.flat_map_reduce(state, &called(&1, context, &2))
  end

  # A call that takes one of several texts does what one of them says.
  defp called([%{path: [], node: node} | _] = places, context, state) do
    places
    |> Choices.parts(node, & &1.choices, context.made)
    |> Enum.flat_map_reduce(state, fn
      {:always, places}, state ->
        used(places, context, state)

      {:some, places}, state ->
        Enum.flat_map_reduce(places, state, &chosen([[&1]], :some, context, &2))

      {:one_of, of, ways}, state ->
        chosen(ways, of, context, state)
    end)
  end

  defp called([%{path: [%{method: nil} = may | _]} | _] = places, context, state) do
    {lines, state} = at_node(places, context, state)
    {under(may.condition, lines), state}
  end

  # What a method does is shown once if it is long, else at each call.
  defp called([%{path: [%{method: method} | _]} | _] = places, context, state) do
    key = {context.from, for(%{use: use, path: path} <- places, do: {use.link, path})}

    case state.drawn do
      %{^key => :long} ->
        {[note(context.from, "#{Signature.label(method)} as above")], state}

      _ ->
        [%{path: left, scope: scope} | _] = places
        no_note = fn _, state -> {[], state} end
        # What runs in parallel in it is not told here.
        parts =
          places
          |> places()
          |> Enum.map(&put_in(&1.use.parallel, false))
          |> in_order(Concurrent.read(nil))

        draw = &arranged(parts, {context.from, hd(places).use.parallel}, &1, no_note)
        {lines, state} = in_scope(scope, length(left), state, draw)

        long = if length(lines) > @repeated, do: :long, else: :short
        {lines, put_in(state.drawn[key], long)}
    end
  end

  defp chosen(ways, choice, context, state) do
    {ways, state} = Enum.map_reduce(ways, state, &used(&1, context, &2))
    {Choices.lines(ways, choice, context.from), state}
  end

  # Uses of contracts that look the same (a topic in two clusters of the
  # profiles) are drawn once.
  defp used(places, %{from: from}, state) do
    {lines, state} =
      Enum.map_reduce(places, state, fn %{use: use, below: below}, state ->
        {lines, state} = use_lines(use, below, from, state)
        framed(use, from, List.flatten(lines), state)
      end)

    {lines |> Enum.dedup() |> List.flatten(), state}
  end

  defp under(:always, lines), do: lines

  defp under(condition, lines) do
    text = Mermaid.escape_wrapped(Flow.text(condition) || "condition unknown")

    # Nothing but the same block inside says the same once.
    if List.first(lines) == "  opt #{text}" and
         Enum.find_index(lines, &(&1 == "  end")) == length(lines) - 1,
       do: lines,
       else: opt(text, lines)
  end

  defp opt(text, lines), do: ["  opt #{text}"] ++ Frames.indent(lines) ++ ["  end"]

  ## One use

  defp use_lines(use, below, from, state) do
    case use.link.type do
      "requests" -> request(use, below, from, state)
      "publishes" -> publish(use, below, from, state)
      _stored -> stored(use, from, state)
    end
  end

  defp request(use, [], from, state) do
    {to, state} = contract_lifeline(state, use)
    {[message(from, to, arrow(use), use.element.name) | end_note(use, to)], state}
  end

  # Several maps serve the request: one of them answers it, each in a
  # branch of its own.
  defp request(use, [{%{one_of: _}, _} | crossings], from, state) do
    {branches, state} =
      Enum.map_reduce(crossings, state, fn {%{crossing: step}, _} = crossing, state ->
        {lines, state} = request(use, [crossing], from, state)
        {{step.map, Frames.indent(lines)}, state}
      end)

    [{first, lines} | rest] = branches
    others = Enum.flat_map(rest, fn {map, lines} -> ["  else map #{label(map)}" | lines] end)
    {["  alt map #{label(first)}" | lines] ++ others ++ ["  end"], state}
  end

  defp request(use, offers, from, state) do
    Enum.flat_map_reduce(offers, state, fn
      {%{crossing: step}, []}, state ->
        unreached(step, from, {arrow(use), use.element.name, :back}, state)

      {%{crossing: step}, below}, state ->
        use = if step.certain, do: use, else: Map.put(use, :possible, true)
        request(use, below, from, state)

      offer, state ->
        offered(use, offer, from, state)
    end)
  end

  # Where the flow enters each other map: the lifeline of what serves the
  # contract it enters at, by map and contract.
  defp entered(steps) do
    steps
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.reduce(%{}, fn
      [%{crossing: %{map: map, id: id}}, %{shown: shown, map: map}], entered ->
        Map.put_new(entered, {map, id}, {:element, map, shown.id})

      _pair, entered ->
        entered
    end)
  end

  # Another map that the flow does not enter: it was drawn above (and
  # the message goes to where it entered then), the bound cut it, or it
  # is not built. A request returns all the same.
  defp unreached(step, from, {arrow, text, back}, state) do
    key = Map.get(state.entered, {step.map, step.id}, {:map, step.map, step.id})
    {to, state} = lifeline(state, key, step.name, step.map)
    notes = Impact.step_notes(step)
    back = if back == :back, do: [message(to, from, "-->>", "")], else: []
    {[message(from, to, arrow, text), note(to, Enum.join(notes, ", ")) | back], state}
  end

  defp offered(use, {offer, uses}, from, state) do
    runs =
      if Map.get(use, :possible), do: :possible, else: Runs.runs(offer.link)

    text = use.element.name <> Aspects.mark(runs)
    {to, state} = shown_lifeline(state, offer)
    draw = &in_scope(offer.scope, nil, &1, fn state -> uses(uses, to, state, offer) end)
    {inner, state} = in_scope(:none, nil, state, draw)

    framed(
      offer,
      from,
      [message(from, to, arrow(use), text) | end_note(offer, to)] ++
        inner ++ [message(to, from, "-->>", "")],
      state
    )
  end

  defp publish(use, listeners, from, state) do
    {channel, state} = contract_lifeline(state, use)
    listeners = across(listeners)

    {rest, state} =
      Enum.flat_map_reduce(listeners, state, fn
        {%{crossing: step}, []}, state ->
          unreached(step, channel, {"-)", "message", :on}, state)

        listener, state ->
          at_its_time(listener, use, channel, state)
      end)

    none =
      case use.end do
        "no_provider" ->
          ["  Note right of #{channel}: #{Words.unserved("publishes", use.unread)}"]

        "no_provider_maps" ->
          [
            "  Note right of #{channel}: #{Words.unserved("publishes", use.unread, "among the maps")}"
          ]

        _ ->
          []
      end

    arrow =
      if Enum.any?(listeners, &(listen_arrow(elem(&1, 0)) == "->>")), do: "->>", else: "-)"

    order =
      if use.any_order,
        do: ["  Note right of #{channel}: #{SdmapReach.Words.any_order()}"],
        else: []

    sent = [message(from, channel, arrow, "publish") | end_note(use, channel)]
    {sent ++ none ++ order ++ rest, state}
  end

  # A listener that waits for the end of the sender's transaction is drawn there, if the
  # diagram has it.
  defp at_its_time({listener, uses}, use, channel, state) do
    way = if state.left, do: Enum.take(use.path, -state.left), else: use.path
    within = Transaction.under(state.within, often(way))
    {moment, link} = Transaction.settle(listener.link, within)
    listener = {%{listener | link: link}, uses}

    case moment do
      :never ->
        text = Sequence.note(:unheard, [Signature.label(elem(listener, 0).element)])
        {[note(channel, text)], state}

      now when now in [:now, nil] ->
        same? = Concurrent.at_once?(link)
        within = if same?, do: within, else: Transaction.entered(link)
        {lines, done} = listened_in(within, listener, channel, state)
        within = if same?, do: Transaction.back(state.within, done.within), else: state.within
        {lines, %{done | within: within}}

      at ->
        {lines, done} =
          within |> Transaction.waiting(at) |> listened_in(listener, channel, state)

        within = Transaction.wait(within, at, {use.element.name, lines}, done.within)
        {[], %{done | within: Transaction.back(state.within, within)}}
    end
  end

  # How often the code goes a way.
  defp often(way) do
    cond do
      Enum.any?(way, &again?/1) -> :each
      Enum.any?(way, &(&1.condition != :always)) -> :sometimes
      true -> :once
    end
  end

  defp again?(%{method: %Element{} = method, nodes: [_ | _] = nodes}),
    do: MethodRun.repeated?(method, nodes)

  defp again?(_at), do: false

  # The listener, all of whose way lies in the transaction `within`.
  defp listened_in(within, listener, channel, state) do
    {lines, done} = listened(listener, channel, %{state | within: within, left: nil})
    {lines, %{done | left: state.left}}
  end

  defp listened({listener, uses}, channel, state) do
    {to, state} = shown_lifeline(state, listener)
    {inner, state} = in_scope(listener.scope, nil, state, &uses(uses, to, &1, listener))
    sent = message(channel, to, listen_arrow(listener), received(listener))
    lines = [sent | end_note(listener, to)] ++ inner
    framed(listener, channel, lines, state)
  end

  # What `draw` gives in the transaction that a call with this scope runs in, and behind it
  # what waits for its end, if it begins one. `left` is how many places of a path (`path` of
  # a use) lie within the call, `nil` for all.
  defp in_scope(scope, left, state, draw) do
    left = if Transaction.opens?(scope, state.within), do: left, else: state.left
    within = Transaction.enter(state.within, scope)
    {lines, done} = draw.(%{state | within: within, left: left})
    {ended, within} = Transaction.leave(state.within, scope, done.within)

    ended =
      for {often, {name, lines}} <- Enum.uniq(ended),
          line <- sent(Words.sent(often, name), lines),
          do: line

    {lines ++ ended, %{done | within: within, left: state.left}}
  end

  defp sent(nil, lines), do: lines

  defp sent({block, text}, lines),
    do: ["  #{block} #{Mermaid.escape_wrapped(text)}"] ++ Frames.indent(lines) ++ ["  end"]

  # The listeners in other maps take the place of the step into them.
  defp across(listeners) do
    Enum.flat_map(listeners, fn
      {%{crossing: step}, [_ | _] = below} ->
        for {listener, uses} <- across(below),
            do: {Map.put(listener, :possible, not step.certain), uses}

      {%{one_of: _}, _} ->
        []

      listener ->
        [listener]
    end)
  end

  # A listener that runs before publishing returns gets a synchronous message.
  defp listen_arrow(listener),
    do: if(SdmapReach.Concurrent.at_once?(listener.link), do: "->>", else: "-)")

  # As in the diagrams of `SdmapUml.Sequence`.
  defp received(%{link: link} = listener) do
    runs = if listener[:possible], do: :possible, else: Runs.runs(link)
    "message" <> Aspects.mark(runs, SdmapReach.Words.received(link))
  end

  defp stored(use, from, state) do
    {to, state} = contract_lifeline(state, use)
    {[message(from, to, arrow(use), SdmapReach.Words.does(use.link))], state}
  end

  # The method does not wait for a use in parallel.
  defp arrow(%{parallel: true}), do: "-)"
  defp arrow(_use), do: "->>"

  # Where a step does not show what follows it.
  defp end_note(%{seen: true}, at), do: ["  Note right of #{at}: shown above"]

  defp end_note(%{cut: true}, at),
    do: ["  Note right of #{at}: #{SdmapReach.Words.deeper()}"]

  defp end_note(_step, _at), do: []

  defp message(from, to, arrow, text), do: "  #{from}#{arrow}#{to}: #{label(text)}"

  ## Lifelines

  # What a step shows, in its map: elements of two maps may have the same
  # id.
  defp shown_lifeline(state, %{shown: element} = step) do
    map = Map.get(step, :map)
    names = if contract?(element), do: [element.name], else: Names.of_class(element)
    lifeline(state, {:element, map, element.id}, names, map)
  end

  # A contract's lifeline: its name and technology, or for a request
  # that no source serves, the service it goes to. Contracts of the same
  # address and technology in one map share one.
  defp contract_lifeline(
         state,
         %{
           element: contract,
           end: ending,
           link: %{type: "requests"}
         } = use
       )
       when ending in ["no_provider", "no_provider_maps"] do
    c = contract_attribute(contract)
    namespace = c["namespace"]
    name = if is_binary(namespace), do: namespace, else: c["technology"] || contract.name

    outside =
      if ending == "no_provider",
        do: Words.about_all("outside the map", use.unread),
        else: Words.unserved("requests", use.unread, "among the maps")

    lifeline(state, {:outside, name}, "#{name} (#{outside})")
  end

  # A contract of another map, such as its tables, is that map's own and
  # stands in its box.
  defp contract_lifeline(state, %{element: contract} = use) do
    map = Map.get(use, :map)

    case contract_attribute(contract) do
      %{"address" => address, "technology" => technology}
      when is_binary(address) and is_binary(technology) ->
        name = Impact.display(contract)
        name = if contract.attributes["known_from"], do: name, else: "#{name} (#{technology})"
        lifeline(state, {:contract, map, technology, address}, name, map)

      _ ->
        lifeline(state, {:contract, map, contract.name}, contract.name, map)
    end
  end

  defp contract_attribute(contract) do
    case contract.attributes["contract"] do
      %{} = c -> c
      _ -> %{}
    end
  end

  defp lifeline(state, key, name, map \\ nil) do
    case Map.fetch(state.ids, key) do
      {:ok, id} ->
        {id, state}

      :error ->
        id = "p#{map_size(state.ids)}"

        {id,
         %{
           state
           | ids: Map.put(state.ids, key, id),
             lifelines: [{id, key, List.wrap(name), map} | state.lifelines]
         }}
    end
  end

  # Of the lifelines of one map, classes of the same name get as much of
  # their whole name as tells them apart.
  defp told_apart(lifelines),
    do: Names.apart(lifelines, &elem(&1, 2), &put_elem(&1, 2, [&2]))

  # The caller, the lifelines of each map in a box named after it, in the
  # order they take part, then what lies outside the maps; with one map,
  # no box.
  defp participants(%{home: home} = state) do
    lifelines = Enum.reverse(state.lifelines)
    {outside, inside} = Enum.split_with(lifelines, fn {_, _, _, map} -> is_nil(map) end)

    if Enum.all?(inside, fn {_, _, _, map} -> map == home end) do
      lifelines |> told_apart() |> Enum.map(&participant/1)
    else
      first =
        inside
        |> Enum.with_index()
        |> Enum.reduce(%{}, fn {{_, _, _, map}, i}, first -> Map.put_new(first, map, i) end)

      boxes =
        inside
        |> Enum.group_by(&elem(&1, 3))
        |> Enum.sort_by(fn {map, _} -> first[map] end)
        |> Enum.flat_map(fn {map, lifelines} ->
          ["  box map #{label(map)}" | Enum.map(told_apart(lifelines), &participant/1)] ++
            ["  end"]
        end)

      {caller, outside} = Enum.split_with(outside, fn {_, key, _, _} -> key == :caller end)
      Enum.map(caller, &participant/1) ++ boxes ++ Enum.map(outside, &participant/1)
    end
  end

  defp participant({id, key, [name | _], _map}) do
    kind = if key == :caller, do: "actor", else: "participant"
    "  #{kind} #{id} as #{label(name)}"
  end

  defp contract?(element), do: SdmapSpec.Contract.concept(element.type) != nil

  defp label(""), do: " "
  defp label(text), do: Mermaid.escape(text)
end
