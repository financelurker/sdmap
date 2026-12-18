# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli.Diagram.Abstract do
  @moduledoc """
  The sequence diagram of a view with abstractions: the chain of
  `sdm query chain` in that view (`SdmCore.Query.Abstract`) drawn as a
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

  Names are written as entity codes (`SdmUml.Mermaid.escape/1`). The
  result depends only on the steps, which are sorted.
  """

  alias SdmCore.Query.Flow
  alias SdmSdk.Element
  alias SdmUml.Mermaid

  @typedoc "A step of the abstract chain, as `SdmCore.Query.chain/4` gives it with `abstract`."
  @type step :: map()

  @doc """
  The diagram from `start` (a contract or a method, shown in the view as
  `shown`), for `steps`. `total` is the number of steps before the cut;
  if some were cut, a note says so.
  """
  @spec mermaid(Element.t(), Element.t(), [step()], non_neg_integer()) :: String.t()
  def mermaid(start, shown, steps, total) do
    # Steps that intercept are not drawn yet.
    tree = steps |> tree(1) |> drop_intercepts()
    state = %{lifelines: [], ids: %{}}
    {caller, state} = lifeline(state, :caller, "Caller")

    {lines, state} =
      if contract?(start) do
        Enum.flat_map_reduce(tree, state, fn {offer, uses}, state ->
          {to, state} = shown_lifeline(state, offer.shown)
          {inner, state} = uses(uses, to, state, offer.calls)
          {[message(caller, to, "->>", start.name) | inner], state}
        end)
      else
        {to, state} = shown_lifeline(state, shown)
        {inner, state} = uses(tree, to, state)
        {[message(caller, to, "->>", SdmUml.Signature.label(start)) | inner], state}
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

  defp drop_intercepts(nodes) do
    for {step, below} <- nodes, step.link.type != "intercepts", do: {step, drop_intercepts(below)}
  end

  ## Uses of a bean

  defp uses(uses, from, state, calls \\ []) do
    {blocks, {state, noted}} =
      uses
      |> Enum.chunk_by(fn {use, _} -> use.condition end)
      |> Enum.map_reduce({state, MapSet.new()}, fn group, {state, noted} ->
        fresh = group |> Enum.flat_map(fn {use, _} -> use.after end) |> Enum.uniq()
        fresh = Enum.reject(fresh, &MapSet.member?(noted, &1))

        note =
          if fresh == [], do: [], else: ["  Note over #{from}: #{label(Enum.join(fresh, ", "))}"]

        # Uses of contracts that look the same (a topic in two clusters of
        # the profiles) are drawn once.
        {lines, state} =
          Enum.map_reduce(group, state, fn {use, below}, state ->
            use_lines(use, below, from, state)
          end)

        lines = lines |> Enum.dedup() |> List.flatten()

        {{condition(group), note, lines}, {state, Enum.into(fresh, noted)}}
      end)

    rest = Enum.reject(calls, &MapSet.member?(noted, &1))

    trailing =
      if rest == [], do: [], else: ["  Note over #{from}: #{label(Enum.join(rest, ", "))}"]

    {(blocks |> guarded() |> List.flatten()) ++ trailing, state}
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
        "  alt #{label(guard(a))}",
        indent(lines_a),
        "  else #{label(guard(b))}",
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
    do: [note, "  opt #{label(guard(condition))}", indent(lines), "  end"]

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
    {[message(from, to, "->>", use.element.name) | seen_note(use, to)], state}
  end

  defp request(use, offers, from, state) do
    Enum.flat_map_reduce(offers, state, fn {offer, uses}, state ->
      {to, state} = shown_lifeline(state, offer.shown)
      {inner, state} = uses(uses, to, state, offer.calls)

      {[message(from, to, "->>", use.element.name)] ++
         inner ++ [message(to, from, "-->>", "")], state}
    end)
  end

  defp publish(use, listeners, from, state) do
    {channel, state} = contract_lifeline(state, use)

    {rest, state} =
      Enum.flat_map_reduce(listeners, state, fn {listener, uses}, state ->
        {to, state} = shown_lifeline(state, listener.shown)
        {inner, state} = uses(uses, to, state, listener.calls)
        {[message(channel, to, listen_arrow(listener), "message") | inner], state}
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

  @verbs %{"reads" => "read", "writes" => "write", "requires" => "require"}

  defp stored(use, type, from, state) do
    {to, state} = contract_lifeline(state, use)
    {[message(from, to, "->>", Map.get(@verbs, type, type))], state}
  end

  defp seen_note(%{seen: true}, at), do: ["  Note right of #{at}: shown above"]
  defp seen_note(_use, _at), do: []

  defp message(from, to, arrow, text), do: "  #{from}#{arrow}#{to}: #{label(text)}"

  ## Lifelines

  defp shown_lifeline(state, element), do: lifeline(state, {:element, element.id}, element.name)

  # A contract's lifeline: its address and technology, or for a request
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
    c = contract_attribute(contract)

    name =
      case {c["address"], c["technology"]} do
        {address, technology} when is_binary(address) and is_binary(technology) ->
          "#{address} (#{technology})"

        _ ->
          contract.name
      end

    lifeline(state, {:contract, name}, name)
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

  defp contract?(element), do: SdmSpec.Contract.concept(element.type) != nil

  defp label(""), do: " "
  defp label(text), do: Mermaid.escape(text)
end
