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

  A use that does not always happen stands in an `opt` block with its
  conditions, or in an `alt` block with the use after it when that one
  happens exactly when it does not; one whose condition the map cannot
  tell stands in `opt condition unknown`. The calls that reach no
  contract are notes over the bean, each named once: before the use they
  come before, the others at the end.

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
  alias SdmapReach.Concurrent
  alias SdmapSdk.Element
  alias SdmapUml.{Aspects, Mermaid, Sequence}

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
    state = %{lifelines: [], ids: %{}}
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
        {[message(caller, to, "->>", SdmapUml.Signature.label(start)) | inner], state}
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
    if Aspects.before?(link),
      do: {acc, [code]},
      else: {[{last, uses, [code | round]} | rest], []}
  end

  defp intercepting(code, {acc, pending}), do: {acc, [code | pending]}

  defp frames([]), do: []

  defp frames(intercepting) do
    below = Map.new(intercepting, fn {step, below} -> {step.link, below} end)

    intercepting
    |> Enum.map(fn {%{element: code, link: link} = step, _} ->
      class = Map.get(step, :shown)
      by_id = if class, do: %{code.id => code, code.parent => class}, else: %{code.id => code}
      Aspects.entry(link, by_id)
    end)
    |> Aspects.frames()
    |> Enum.map(fn %{json: [name, _, detail], entries: entries} ->
      {before, later} = Enum.split_with(entries, &Aspects.before?(&1.link))
      uses = fn entries -> Enum.flat_map(entries, &below[&1.link]) end
      %{note: name <> " " <> detail, before: uses.(before), after: uses.(later)}
    end)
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

  @no_method %{element: %{attributes: %{}}, calls: []}

  # The uses of a method, with the calls that reach no contract.
  defp uses(uses, from, state, %{element: method, calls: calls} \\ @no_method) do
    concurrent = Concurrent.read(method.attributes["control_flow"])

    {lines, {state, noted}} =
      uses
      |> Enum.map(fn {use, _} = step -> {use.at, use.parallel, step} end)
      |> Concurrent.arrange(concurrent)
      |> arranged(from, {state, MapSet.new()})

    rest = Enum.reject(calls, &MapSet.member?(noted, &1))

    trailing =
      if rest == [], do: [], else: ["  Note over #{from}: #{label(Enum.join(rest, ", "))}"]

    {lines ++ trailing, state}
  end

  # `state` with the calls that a note names already.
  defp arranged(steps, from, state, parallel? \\ false) do
    steps
    |> Enum.chunk_by(&match?({:step, _}, &1))
    |> Enum.flat_map_reduce(state, fn
      [{:step, _} | _] = steps, state ->
        steps
        |> Enum.map(fn {_, {use, below}} -> {%{use | parallel: parallel?}, below} end)
        |> in_order(from, state)

      blocks, state ->
        Enum.flat_map_reduce(blocks, state, &block(&1, from, &2))
    end)
  end

  defp block({:parallel, [{:task, steps}]}, from, state), do: arranged(steps, from, state, true)

  defp block({:parallel, parts}, from, state) do
    {lines, state} =
      parts
      |> Enum.with_index()
      |> Enum.flat_map_reduce(state, fn {{kind, steps}, i}, state ->
        {lines, state} = arranged(steps, from, state, kind != :rest)
        {[Sequence.part(kind, i) | indent(lines)], state}
      end)

    {lines ++ ["  end"], state}
  end

  defp block({note, steps}, from, state) do
    names = Enum.map(steps, fn {use, _} -> use.element.name end)
    {["  Note over #{from}: #{label(Sequence.note(note, names))}"], state}
  end

  # Uses one after the other, those under one condition together.
  defp in_order(uses, from, state) do
    {blocks, state} =
      uses
      |> Enum.chunk_by(fn {use, _} -> use.condition end)
      |> Enum.map_reduce(state, fn group, {state, noted} ->
        fresh = group |> Enum.flat_map(fn {use, _} -> use.after end) |> Enum.uniq()
        fresh = Enum.reject(fresh, &MapSet.member?(noted, &1))

        note =
          if fresh == [], do: [], else: ["  Note over #{from}: #{label(Enum.join(fresh, ", "))}"]

        # Uses of contracts that look the same (a topic in two clusters of
        # the profiles) are drawn once.
        {lines, state} =
          Enum.map_reduce(group, state, fn {use, below}, state ->
            {lines, state} = use_lines(use, below, from, state)
            framed(use, from, List.flatten(lines), state)
          end)

        lines = lines |> Enum.dedup() |> List.flatten()

        {{condition(group), note, lines}, {state, Enum.into(fresh, noted)}}
      end)

    {blocks |> guarded() |> List.flatten(), state}
  end

  defp condition([{use, _} | _]), do: use.condition

  # Blocks of uses under one condition, each after the note of the calls
  # before it, in its `opt`, or two in an `alt` when the second happens
  # exactly when the first does not.
  defp guarded([]), do: []

  defp guarded([{:always, note, lines} | rest]), do: [note, lines | guarded(rest)]

  defp guarded([{a, note_a, lines_a}, {b, note_b, lines_b} | rest])
       when is_list(a) and is_list(b) do
    if negation?(a, b) do
      [
        note_a,
        "  alt #{Mermaid.escape_wrapped(guard(a))}",
        indent(lines_a),
        "  else #{Mermaid.escape_wrapped(guard(b))}",
        indent([note_b, lines_b]),
        "  end" | guarded(rest)
      ]
    else
      [opt(a, note_a, lines_a) | guarded([{b, note_b, lines_b} | rest])]
    end
  end

  defp guarded([{condition, note, lines} | rest]),
    do: [opt(condition, note, lines) | guarded(rest)]

  defp opt(condition, note, lines),
    do: [note, "  opt #{Mermaid.escape_wrapped(guard(condition))}", indent(lines), "  end"]

  defp guard(nil), do: "condition unknown"
  defp guard(conditions), do: Flow.text(conditions)

  defp negation?(a, b) do
    {prefix_a, [last_a]} = Enum.split(a, -1)
    {prefix_b, [last_b]} = Enum.split(b, -1)
    prefix_a == prefix_b and opposite?(last_a, last_b)
  end

  defp opposite?("if not (" <> rest, "if " <> plain), do: rest == plain <> ")"
  defp opposite?("if " <> plain, "if not (" <> rest), do: rest == plain <> ")"

  defp opposite?(a, b) do
    String.replace_suffix(a, " holds", "") == String.replace_suffix(b, " fails", "") and
      String.ends_with?(a, " holds") and String.ends_with?(b, " fails")
  end

  defp indent(lines), do: Enum.map(List.flatten(lines), &("  " <> &1))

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
