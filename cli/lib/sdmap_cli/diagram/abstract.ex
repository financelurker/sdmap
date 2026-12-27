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
      listener), and then also to the channel;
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
  specification's "Cross-cutting behaviour") is a frame round it: a
  `rect` with a note, as `SdmapUml.Aspects` makes the frames, from the
  outside in, holding the uses of the code that intercepts, before the
  step for `before` and `around`, after it otherwise.

  Names are written as entity codes (`SdmapUml.Mermaid.escape/1`). The
  result depends only on the steps, which are sorted.
  """

  alias SdmapCli.Query.Impact
  alias SdmapCore.Query.Flow
  alias SdmapReach.{Blocks, Concurrent, Words}
  alias SdmapSdk.Element
  alias SdmapUml.{Aspects, Mermaid, Sequence, Signature}

  # Up to this many lines, what a method does is drawn at each of its calls.
  @repeated 5

  @typedoc "A step of the abstract chain, as `SdmapCore.Query.chain/4` gives it with `abstract`."
  @type step :: map()

  @doc """
  The diagram from `start` (a contract or a method, shown in the view as
  `shown`), for `steps`. `total` is the number of steps before the cut;
  if some were cut, a note says so.
  """
  @spec mermaid(Element.t(), Element.t(), [step()], non_neg_integer()) :: String.t()
  def mermaid(start, shown, steps, total) do
    tree = steps |> tree(1) |> attach()
    state = %{lifelines: [], ids: %{}, noted: MapSet.new(), drawn: %{}}
    {caller, state} = lifeline(state, :caller, "Caller")

    {lines, state} =
      if contract?(start) do
        Enum.flat_map_reduce(tree, state, fn {offer, uses}, state ->
          {to, state} = shown_lifeline(state, offer.shown)
          {inner, state} = uses(uses, to, state, offer)
          framed(offer, caller, [message(caller, to, "->>", start.name) | inner], state)
        end)
      else
        {to, state} = shown_lifeline(state, shown)
        {inner, state} = uses(tree, to, state, %{element: start, calls: []})
        {[message(caller, to, "->>", Signature.label(start)) | inner], state}
      end

    more = if total > length(steps), do: ["  Note over #{caller}: more steps not shown"], else: []

    Enum.join(
      ["sequenceDiagram" | participants(state)] ++ lines ++ more,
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

  ## Frames of cross-cutting behaviour

  # The steps that intercept become the frames of the step they run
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

    for {step, below, round} <- Enum.reverse(acc),
        do: {Map.put(step, :frames, frames(Enum.reverse(round))), below}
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

  defp frames([]), do: []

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

    round |> Map.get(nil, []) |> Enum.map(&entry(&1, round, by_id)) |> frames(below)
  end

  defp entry(link, round, by_id), do: link |> nested(round) |> Aspects.entry(by_id)

  # Two that intercept each other stand round each other once.
  defp nested(%{from: code} = link, round) do
    {here, round} = Map.pop(round, code, [])
    {link, Enum.map(here, &nested(&1, round))}
  end

  defp frames(entries, below) do
    entries
    |> Aspects.frames()
    |> Enum.map(fn %{json: [name, _, detail]} = frame ->
      {before, later} = Aspects.code(frame)
      uses = fn entries -> Enum.flat_map(entries, &uses_of(&1, below)) end
      %{note: name <> " " <> detail, before: uses.(before), after: uses.(later)}
    end)
  end

  # The uses of code, with those of what runs round it.
  defp uses_of(%{link: link, round: round}, below) do
    {before, later} = Enum.split_with(round, &Aspects.before?(&1.link))
    uses = &Enum.flat_map(&1, fn entry -> uses_of(entry, below) end)
    uses.(before) ++ below[link] ++ uses.(later)
  end

  # Lines inside the frames of a step, the first outermost.
  defp framed(step, from, lines, state) do
    step
    |> Map.get(:frames, [])
    |> Enum.reverse()
    |> Enum.reduce({lines, state}, fn frame, {lines, state} ->
      {before, state} = uses(frame.before, from, state)
      {later, state} = uses(frame.after, from, state)

      {[
         "  rect rgba(127, 127, 127, 0.12)",
         "  Note over #{from}: #{label(frame.note)}"
       ] ++ List.flatten([before, lines, later]) ++ ["  end"], state}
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
      |> Enum.map(fn {use, below} -> %{use: use, below: below, path: use.path, node: nil} end)
      |> places()
      |> Enum.map(&{&1.node, &1.use.parallel, &1})
      |> Concurrent.arrange(concurrent)
      |> arranged(from, %{state | noted: MapSet.new()})

    {rest, state} = noted(calls, from, state)
    {lines ++ rest, %{state | noted: outer}}
  end

  # The calls that no note of the method names yet.
  defp noted(names, from, state) do
    fresh = names |> Enum.uniq() |> Enum.reject(&MapSet.member?(state.noted, &1))
    state = %{state | noted: Enum.into(fresh, state.noted)}
    {if(fresh == [], do: [], else: [note(from, Enum.join(fresh, ", "))]), state}
  end

  defp note(at, text), do: "  Note over #{at}: #{label(text)}"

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

  defp arranged(steps, from, state, parallel? \\ false) do
    steps
    |> Enum.chunk_by(&match?({:step, _}, &1))
    |> Enum.flat_map_reduce(state, fn
      [{:step, _} | _] = steps, state ->
        steps
        |> Enum.map(fn {_, place} -> put_in(place.use.parallel, parallel?) end)
        |> in_blocks(from, state, &noted(calls_before(&1), from, &2))

      blocks, state ->
        Enum.flat_map_reduce(blocks, state, &parallel(&1, from, &2))
    end)
  end

  defp calls_before(places), do: Enum.flat_map(places, & &1.use.after)

  defp parallel({:parallel, [{:task, steps}]}, from, state),
    do: arranged(steps, from, state, true)

  defp parallel({:parallel, parts}, from, state) do
    {lines, state} =
      parts
      |> Enum.with_index()
      |> Enum.flat_map_reduce(state, fn {{kind, steps}, i}, state ->
        {lines, state} = arranged(steps, from, state, kind != :rest)
        {[Sequence.part(kind, i) | indent(lines)], state}
      end)

    {lines ++ ["  end"], state}
  end

  defp parallel({note, steps}, from, state) do
    names = steps |> Enum.map(& &1.use.element.name) |> Enum.uniq()
    {[note(from, Sequence.note(note, names))], state}
  end

  ## The blocks of a method

  # The uses at places of one method in the blocks of its control flow.
  # `before` gives the lines before each outermost block.
  defp in_blocks([%{path: [%{method: method} | _]} | _] = places, from, state, before) do
    nodes = for %{node: i} when i != nil <- places, uniq: true, do: i
    flow = method.attributes["control_flow"]
    blocks = if nodes != [], do: Blocks.read(flow, nodes)
    shown = MapSet.new(shown(blocks || []))
    {placed, others} = Enum.split_with(places, &(&1.node in shown))
    # One that has a place needs none where the code never runs.
    known = MapSet.new(placed, &{&1.use.link, &1.path})
    others = Enum.reject(others, &({&1.use.link, &1.path} in known))
    start = Enum.min_by(placed, & &1.node, fn -> nil end)
    {first, last} = Enum.split_while(others, &(start == nil or &1.node < start.node))

    context = %{
      from: from,
      method: method,
      nodes: flow["nodes"],
      at: Enum.group_by(placed, & &1.node)
    }

    blocks = apart(first) ++ (blocks || []) ++ apart(last)

    Enum.flat_map_reduce(blocks, state, fn block, state ->
      {note, state} = before.(uses_in(block, context), state)
      {lines, state} = block(block, context, state)
      {note ++ lines, state}
    end)
  end

  # The uses that no block has, those under one condition together.
  defp apart(places) do
    for group <- Enum.chunk_by(places, &hd(&1.path).condition), do: {:apart, group}
  end

  defp uses_in({:apart, places}, _context), do: places
  defp uses_in(block, context), do: [block] |> shown() |> Enum.flat_map(&context.at[&1])

  # The nodes in blocks.
  defp shown(blocks) do
    Enum.flat_map(blocks, fn
      {:node, i} -> [i]
      {:choice, ways} -> Enum.flat_map(ways, fn {_, on} -> shown(on) end)
      {:loop, _, _, on} -> shown(on)
      {:try, on, options} -> shown(on) ++ Enum.flat_map(options, fn {_, on} -> shown(on) end)
      _end -> []
    end)
  end

  defp blocks(blocks, context, state) do
    {lines, state} = Enum.flat_map_reduce(blocks, state, &block(&1, context, &2))
    {indent(lines), state}
  end

  defp block({:apart, [%{path: [place | _]} | _] = places}, context, state) do
    {lines, state} = at_node(places, context, state)
    {under(place.condition, lines), state}
  end

  defp block({:node, i}, context, state), do: at_node(context.at[i], context, state)

  defp block({:choice, [{condition, on}]}, context, state) do
    kind = if ends?(List.last(on)), do: "break", else: "opt"
    {lines, state} = blocks(on, context, state)
    {["  #{kind} #{guard(condition, context)}"] ++ lines ++ ["  end"], state}
  end

  defp block({:choice, ways}, context, state) do
    {lines, state} =
      ways
      |> Enum.with_index()
      |> Enum.flat_map_reduce(state, fn {{condition, on}, i}, state ->
        {lines, state} = blocks(on, context, state)
        kind = if i == 0, do: "alt", else: "else"
        {["  #{kind} #{guard(condition, context)}" | lines], state}
      end)

    {lines ++ ["  end"], state}
  end

  defp block({:loop, place, condition, on}, context, state) do
    {lines, state} = blocks(on, context, state)
    {["  loop #{repeated(place, condition, on, context)}"] ++ lines ++ ["  end"], state}
  end

  defp block({:try, on, options}, context, state) do
    {lines, state} = blocks(on, context, state)

    {caught, state} =
      Enum.flat_map_reduce(options, state, fn {names, on}, state ->
        {lines, state} = blocks(on, context, state)
        name = Mermaid.escape_wrapped("if #{Words.caught(names)} is thrown")
        {["  option #{name}" | lines], state}
      end)

    {["  critical until an exception"] ++ lines ++ caught ++ ["  end"], state}
  end

  defp block(:leave, context, state), do: {[note(context.from, "leaves the loop")], state}

  defp block({:end, how}, context, state) do
    method = Signature.label(context.method)

    text =
      case how do
        :return -> "#{method} ends here"
        :throw -> "#{method} ends with an exception"
        :fail -> "leaves the block with an exception"
      end

    {[note(context.from, text)], state}
  end

  defp ends?(block), do: block == :leave or match?({:end, _}, block)

  defp repeated(place, condition, _on, context) when condition != nil do
    text = Mermaid.escape_wrapped("while #{words(condition, context)}")
    if place == :after, do: "at least once, #{text}", else: text
  end

  defp repeated(_place, nil, on, _context),
    do: if(left?(on), do: "until it is left below", else: "without end")

  defp left?(blocks) do
    Enum.any?(blocks, fn
      {:choice, ways} -> Enum.any?(ways, fn {_, on} -> left?(on) end)
      {:try, on, options} -> left?(on) or Enum.any?(options, fn {_, on} -> left?(on) end)
      block -> ends?(block)
    end)
  end

  defp guard(condition, context), do: Mermaid.escape_wrapped("if #{words(condition, context)}")

  defp words(condition, context),
    do: Words.text(condition, context.nodes) || "a condition too long to show holds"

  # What stands at one node: the uses of the method itself, and those of
  # each method it calls there.
  defp at_node(places, context, state) do
    places
    |> Enum.map(&%{&1 | path: tl(&1.path)})
    |> Enum.chunk_by(fn
      %{path: [%{method: nil, condition: condition} | _]} -> {:may, condition}
      %{path: [%{method: method} | _]} -> method.id
      %{path: []} -> nil
    end)
    |> Enum.flat_map_reduce(state, &called(&1, context, &2))
  end

  # Uses of contracts that look the same (a topic in two clusters of the
  # profiles) are drawn once.
  defp called([%{path: []} | _] = places, %{from: from}, state) do
    {lines, state} =
      Enum.map_reduce(places, state, fn %{use: use, below: below}, state ->
        {lines, state} = use_lines(use, below, from, state)
        framed(use, from, List.flatten(lines), state)
      end)

    {lines |> Enum.dedup() |> List.flatten(), state}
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
        {lines, state} =
          places |> places() |> in_blocks(context.from, state, fn _, state -> {[], state} end)

        long = if length(lines) > @repeated, do: :long, else: :short
        {lines, put_in(state.drawn[key], long)}
    end
  end

  defp under(:always, lines), do: lines

  defp under(condition, lines) do
    text = Mermaid.escape_wrapped(Flow.text(condition) || "condition unknown")
    ["  opt #{text}"] ++ indent(lines) ++ ["  end"]
  end

  defp indent(lines), do: Enum.map(lines, &("  " <> &1))

  ## One use

  defp use_lines(use, below, from, state) do
    case use.link.type do
      "requests" -> request(use, below, from, state)
      "publishes" -> publish(use, below, from, state)
      type -> stored(use, type, from, state)
    end
  end

  defp request(use, [], from, state) do
    {to, state} = contract_lifeline(state, use)
    {[message(from, to, arrow(use), use.element.name) | seen_note(use, to)], state}
  end

  defp request(use, offers, from, state) do
    Enum.flat_map_reduce(offers, state, fn {offer, uses}, state ->
      {to, state} = shown_lifeline(state, offer.shown)
      {inner, state} = uses(uses, to, state, offer)

      framed(
        offer,
        from,
        [message(from, to, arrow(use), use.element.name)] ++
          inner ++ [message(to, from, "-->>", "")],
        state
      )
    end)
  end

  defp publish(use, listeners, from, state) do
    {channel, state} = contract_lifeline(state, use)

    {rest, state} =
      Enum.flat_map_reduce(listeners, state, fn {listener, uses}, state ->
        {to, state} = shown_lifeline(state, listener.shown)
        {inner, state} = uses(uses, to, state, listener)

        framed(
          listener,
          channel,
          [message(channel, to, listen_arrow(listener), received(listener)) | inner],
          state
        )
      end)

    none =
      if use.end == "no_provider",
        do: ["  Note right of #{channel}: no listener in the map"],
        else: []

    arrow =
      if Enum.any?(listeners, &(listen_arrow(elem(&1, 0)) == "->>")), do: "->>", else: "-)"

    {[message(from, channel, arrow, "publish") | seen_note(use, channel)] ++ none ++ rest, state}
  end

  # A listener that runs before publishing returns (`synchronous: true`
  # on its `listens` link) gets a synchronous message.
  defp listen_arrow(%{link: %{attributes: %{"synchronous" => true}}}), do: "->>"
  defp listen_arrow(_listener), do: "-)"

  # As in the diagrams of `SdmapUml.Sequence`.
  defp received(%{link: link}),
    do:
      "message" <>
        SdmapUml.Aspects.mark(if(SdmapReach.unsure?(link), do: :possible, else: :always))

  @verbs %{"reads" => "read", "writes" => "write", "requires" => "require"}

  defp stored(use, type, from, state) do
    {to, state} = contract_lifeline(state, use)
    {[message(from, to, arrow(use), Map.get(@verbs, type, type))], state}
  end

  # The method does not wait for a use in parallel.
  defp arrow(%{parallel: true}), do: "-)"
  defp arrow(_use), do: "->>"

  defp seen_note(%{seen: true}, at), do: ["  Note right of #{at}: shown above"]
  defp seen_note(_use, _at), do: []

  defp message(from, to, arrow, text), do: "  #{from}#{arrow}#{to}: #{label(text)}"

  ## Lifelines

  defp shown_lifeline(state, element), do: lifeline(state, {:element, element.id}, element.name)

  # A contract's lifeline: its name and technology, or for a request
  # that no source serves, the service it goes to. Contracts of the same
  # address and technology share one.
  defp contract_lifeline(state, %{
         element: contract,
         end: "no_provider",
         link: %{type: "requests"}
       }) do
    c = contract_attribute(contract)
    namespace = c["namespace"]
    name = if is_binary(namespace), do: namespace, else: c["technology"] || contract.name
    lifeline(state, {:outside, name}, "#{name} (outside the map)")
  end

  defp contract_lifeline(state, %{element: contract}) do
    case contract_attribute(contract) do
      %{"address" => address, "technology" => technology}
      when is_binary(address) and is_binary(technology) ->
        name = "#{Impact.display(contract)} (#{technology})"
        lifeline(state, {:contract, technology, address}, name)

      _ ->
        lifeline(state, {:contract, contract.name}, contract.name)
    end
  end

  defp contract_attribute(contract) do
    case contract.attributes["contract"] do
      %{} = c -> c
      _ -> %{}
    end
  end

  defp lifeline(state, key, name) do
    case Map.fetch(state.ids, key) do
      {:ok, id} ->
        {id, state}

      :error ->
        id = "p#{map_size(state.ids)}"

        {id,
         %{
           state
           | ids: Map.put(state.ids, key, id),
             lifelines: [{id, key, name} | state.lifelines]
         }}
    end
  end

  defp participants(state) do
    for {id, key, name} <- Enum.reverse(state.lifelines) do
      kind = if key == :caller, do: "actor", else: "participant"
      "  #{kind} #{id} as #{label(name)}"
    end
  end

  defp contract?(element), do: SdmapSpec.Contract.concept(element.type) != nil

  defp label(""), do: " "
  defp label(text), do: Mermaid.escape(text)
end
