# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Sequence do
  @moduledoc """
  Sequence diagrams from the `calls` links of a map.

  An **entry point** is a method that the outside world reaches: a method
  that `exposes` an element (such as an HTTP endpoint), `listens` on a
  channel (such as a Kafka topic) or `handles` a trigger (such as a
  schedule). Its sequence starts
  with a message from the entry element to the method's class, followed by
  the calls the method makes, each a message from the caller's class to
  the callee's class (a message to itself for a call within one class).

  **Contracts.** A method that `requests` an operation or `publishes` to a
  channel (see `crossings/2`) sends a message to the contract, after its
  calls; the contract passes it on to each method of the map that serves
  the operation or listens on the channel, under the same contract id
  (also in another source of the map), and their calls follow as usual.
  Messages on a channel are asynchronous (an open arrow). Contracts are
  lifelines of their own.

  **Order.** The calls of a method come in the order of their `order`
  attribute (see the specification of `calls` links): the order of the
  code, in which branches and loops are not resolved. Calls without `order`
  follow those with it, by id. The diagram says so in a comment.

  **Depth.** `depth` is how many levels of calls are shown below the entry
  method: 1 shows its own calls, 2 also the calls these make, and so on.

  **Lambda bodies.** A call to a synthetic method (such as the body of a
  lambda, `lambda$welcome$0`) is not shown as a message: the calls it makes
  appear in its place, as if the caller made them.

  **Cycles.** A call of a method that is already being expanded on the way
  down is shown once more, marked as recursion, and not expanded again.

  **Size.** At most #{500} messages per diagram; a note says when more were
  left out.

  Lifelines are the classes in the order they first appear. Everything is a
  pure function of the elements and links given, which callers pass already
  filtered by visibility: a call into a method the map does not contain is
  not shown.
  """

  alias SdmUml.Mermaid

  @max_messages 500

  @typedoc "An entry point: the element reached from outside and the method that serves it."
  @type entry :: %{element: SdmSdk.Element.t(), method: SdmSdk.Element.t()}

  @typedoc """
  A call: the called method and the calls shown below it; or a message to
  a contract, passed on to the methods that offer it.
  """
  @type call ::
          %{method: SdmSdk.Element.t(), recursion: boolean(), calls: [call()]}
          | %{contract: SdmSdk.Element.t(), async: boolean(), calls: [call()]}

  @typedoc """
  The contracts each method uses: a map from a method's id to the
  contracts it requests or publishes to, each with whether its messages
  are asynchronous and the methods that offer it.
  """
  @type crossings :: %{
          String.t() => [
            %{contract: SdmSdk.Element.t(), async: boolean(), handlers: [SdmSdk.Element.t()]}
          ]
        }

  # Realization links followed from the calling side, with whether the
  # message is asynchronous, and the links of the side that offers.
  @uses %{"requests" => false, "publishes" => true}
  @offers ~w(exposes listens)

  @doc "The maximum number of messages in one diagram."
  @spec max_messages() :: pos_integer()
  def max_messages, do: @max_messages

  @doc """
  The calls of each method, in order: a map from a method's id to the ids
  of the methods it calls.
  """
  @spec calls([SdmSdk.Link.t()]) :: %{String.t() => [String.t()]}
  def calls(links) do
    links
    |> Enum.filter(&(&1.type == "calls"))
    |> Enum.group_by(& &1.from)
    |> Map.new(fn {from, list} ->
      {from,
       list
       |> Enum.sort_by(fn l ->
         case Map.get(l.attributes, "order") do
           n when is_integer(n) -> {0, n, l.to}
           _ -> {1, 0, l.to}
         end
       end)
       |> Enum.map(& &1.to)}
    end)
  end

  @doc """
  The entry points of the map, sorted by the name and id of the entry
  element, then the id of the method.
  """
  @spec entry_points([SdmSdk.Element.t()], [SdmSdk.Link.t()]) :: [entry()]
  def entry_points(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})

    for l <- links,
        {element_id, method_id} <- entry_ends(l),
        element = by_id[element_id],
        method = by_id[method_id],
        element != nil and method != nil and method.type == "method" do
      %{element: element, method: method}
    end
    |> Enum.uniq_by(&{&1.element.id, &1.method.id})
    |> Enum.sort_by(&{&1.element.name, &1.element.id, &1.method.id})
  end

  defp entry_ends(%{type: type, from: method, to: element})
       when type in ["exposes", "listens", "handles"],
       do: [{element, method}]

  defp entry_ends(_link), do: []

  @doc """
  The contracts that methods use and the methods on the other side: for
  each method that `requests` an operation or `publishes` to a channel,
  the contract (sorted by name and id) and the methods that `exposes` or
  `listens` on a contract with the same contract id (sorted by key and
  id).
  """
  @spec crossings([SdmSdk.Element.t()], [SdmSdk.Link.t()]) :: crossings()
  def crossings(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})
    contract_id = fn e -> get_in(e.attributes, ["contract", "id"]) || e.id end

    offered =
      for l <- links,
          l.type in @offers,
          contract = by_id[l.to],
          method = by_id[l.from],
          contract != nil and method != nil and method.type == "method",
          reduce: %{} do
        acc -> Map.update(acc, contract_id.(contract), [method], &[method | &1])
      end

    for l <- links,
        Map.has_key?(@uses, l.type),
        contract = by_id[l.to],
        by_id[l.from] != nil and contract != nil,
        reduce: %{} do
      acc ->
        handlers =
          offered
          |> Map.get(contract_id.(contract), [])
          |> Enum.uniq()
          |> Enum.sort_by(&{&1.key, &1.id})

        use = %{contract: contract, async: @uses[l.type], handlers: handlers}
        Map.update(acc, l.from, [use], &[use | &1])
    end
    |> Map.new(fn {from, uses} ->
      {from, uses |> Enum.uniq() |> Enum.sort_by(&{&1.contract.name, &1.contract.id})}
    end)
  end

  @doc """
  The calls below a method, `depth` levels deep, with lambda bodies
  inlined and recursion cut. `by_id` maps element ids to elements, `calls`
  is the result of `calls/1`.
  """
  @spec tree(SdmSdk.Element.t(), non_neg_integer(), map(), map(), crossings()) :: [call()]
  def tree(method, depth, by_id, calls, crossings \\ %{}),
    do: method |> cut_tree(depth, by_id, {calls, crossings}) |> elem(0)

  # The tree and whether calls were left out to stay within the maximum.
  defp cut_tree(method, depth, by_id, graph) do
    {tree, count} = expand(method.id, depth, [method.id], by_id, graph, 0)
    {tree, count > @max_messages}
  end

  defp expand(_id, 0, _path, _by_id, _graph, count), do: {[], count}

  defp expand(id, depth, path, by_id, {_calls, crossings} = graph, count) do
    {own, count} = expand_calls(id, depth, path, by_id, graph, count)

    {crossed, count} =
      crossings
      |> Map.get(id, [])
      |> Enum.reduce({[], count}, fn use, {acc, count} ->
        if count >= @max_messages do
          {acc, @max_messages + 1}
        else
          {handlers, count} = handle(use.handlers, depth, path, by_id, graph, count + 1)
          {[%{contract: use.contract, async: use.async, calls: handlers} | acc], count}
        end
      end)

    {own ++ Enum.reverse(crossed), count}
  end

  # The methods on the other side of a contract, each like a call.
  defp handle(handlers, depth, path, by_id, graph, count) do
    handlers
    |> Enum.reduce({[], count}, fn target, {acc, count} ->
      cond do
        count >= @max_messages ->
          {acc, @max_messages + 1}

        target.id in path ->
          {[%{method: target, recursion: true, calls: []} | acc], count + 1}

        true ->
          {below, count2} =
            expand(target.id, depth - 1, [target.id | path], by_id, graph, count + 1)

          {[%{method: target, recursion: false, calls: below} | acc], count2}
      end
    end)
    |> then(fn {acc, count} -> {Enum.reverse(acc), count} end)
  end

  defp expand_calls(id, depth, path, by_id, {calls, _} = graph, count) do
    calls
    |> Map.get(id, [])
    |> Enum.reduce({[], count}, fn to, {acc, count} ->
      target = by_id[to]

      cond do
        target == nil ->
          {acc, count}

        # One more than the maximum marks a cut tree.
        count >= @max_messages ->
          {acc, @max_messages + 1}

        synthetic?(target) and to not in path ->
          {inner, count} = expand(to, depth, [to | path], by_id, graph, count)
          {Enum.reverse(inner, acc), count}

        synthetic?(target) ->
          {acc, count}

        to in path ->
          {[%{method: target, recursion: true, calls: []} | acc], count + 1}

        true ->
          {below, count2} = expand(to, depth - 1, [to | path], by_id, graph, count + 1)
          {[%{method: target, recursion: false, calls: below} | acc], count2}
      end
    end)
    |> then(fn {acc, count} -> {Enum.reverse(acc), count} end)
  end

  defp synthetic?(element), do: "synthetic" in Map.get(element.attributes, "access", [])

  @doc "The number of messages below the entry message in a tree."
  @spec size([call()]) :: non_neg_integer()
  def size(tree), do: Enum.reduce(tree, 0, &(&2 + 1 + size(&1.calls)))

  @doc """
  The Mermaid `sequenceDiagram` of an entry point, `depth` levels deep.
  Names are written as entity codes (see `SdmUml.Mermaid.escape/1`).
  """
  @spec mermaid(entry(), pos_integer(), map(), map(), crossings()) :: String.t()
  def mermaid(%{element: element, method: method}, depth, by_id, calls, crossings \\ %{}) do
    {tree, cut?} = cut_tree(method, depth, by_id, {calls, crossings})
    first = class_of(method, by_id)
    lifelines = lifelines([first | classes(tree, by_id)])
    ids = lifelines |> Enum.with_index() |> Map.new(fn {c, i} -> {c, "p#{i + 1}"} end)

    lines =
      [
        "sequenceDiagram",
        "  %% Calls in the order of the code: branches and loops are not shown.",
        "  participant p0 as #{label(element.name)}"
      ] ++
        Enum.map(lifelines, &"  participant #{ids[&1]} as #{label(name_of(&1, by_id))}") ++
        ["  p0->>#{ids[first]}: #{label(method.name)}"] ++
        messages(tree, first, ids, by_id) ++
        if(cut?,
          do: ["  Note over #{ids[first]}: more calls not shown"],
          else: []
        )

    Enum.map_join(lines, &(&1 <> "\n"))
  end

  defp messages(tree, from, ids, by_id, arrow \\ "->>") do
    Enum.flat_map(tree, fn
      %{contract: contract} = use ->
        arrow = if use.async, do: "-)", else: "->>"
        line = "  #{ids[from]}#{arrow}#{ids[contract.id]}: #{label(contract.name)}"
        [line | messages(use.calls, contract.id, ids, by_id, arrow)]

      call ->
        to = class_of(call.method, by_id)
        line = "  #{ids[from]}#{arrow}#{ids[to]}: #{label(call.method.name)}"

        if call.recursion,
          do: [line, "  Note right of #{ids[to]}: recursion"],
          else: [line | messages(call.calls, to, ids, by_id)]
    end)
  end

  defp classes(tree, by_id) do
    Enum.flat_map(tree, fn
      %{contract: contract} = use -> [contract.id | classes(use.calls, by_id)]
      call -> [class_of(call.method, by_id) | classes(call.calls, by_id)]
    end)
  end

  defp lifelines(classes), do: Enum.uniq(classes)

  # The class a method belongs to, or the method itself if its parent is
  # not in the map.
  defp class_of(method, by_id) do
    case by_id[method.parent] do
      %{type: "class", id: id} -> id
      _ -> method.id
    end
  end

  defp name_of(id, by_id), do: by_id[id].name

  defp label(""), do: " "
  defp label(text), do: Mermaid.escape(text)
end
