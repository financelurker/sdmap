# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Escapes do
  @moduledoc """
  Out of which methods an error of the map may come: from where the code
  creates it up through the callers, unless a `catch` on the way stops it.

      Order find(String id) { throw new Missing(id); }
      String show(String id) { try { find(id); } catch (Missing m) { return "none"; } … }

  `Missing` comes out of `find`, but not out of `show`. A handler stops an error
  if it names its class or one above it, unless it may throw it again.

  An error that the code creates and does not throw at once, such as one that a
  method returns, may be thrown later: by a method that throws what a field, a
  parameter or a call gives. In doubt an error comes out.

  An analyzer of a language leaves two things in the elements for this alone: in a `control_flow`, what each
  `throw` throws (`thrown`, each with its `node` and the `value`), and in a class
  the known classes above the last that the map has (`above`). `without_helpers/1` takes them out.

  Each error goes up each call at most once, so the work grows with the calls,
  times the errors asked for.
  """

  alias SdmapSdk.{Element, Link}

  @typedoc """
  A method that runs another: by a `calls` link, through the contract that its `publishes`
  link names, or as nothing in its code shows (`nil`).
  """
  @type edge :: {from :: String.t(), to :: String.t(), Link.t() | nil}

  @doc """
  For each class of an error the ids of the methods that it may come out of.
  `classes` has the ids of its constructors, and of the methods that hand on the
  class; `edges` what runs what.
  """
  @spec find(
          %{String.t() => {[String.t()], [String.t()]}},
          [edge()],
          %{String.t() => Element.t()}
        ) :: %{String.t() => MapSet.t(String.t())}
  def find(classes, edges, by_id) do
    callers = Enum.group_by(edges, &elem(&1, 1), fn {from, _to, link} -> {from, link} end)
    flows = flows(edges, by_id)
    named = Map.new(by_id, fn {_id, e} -> {e.key, e} end)
    lineage = &lineage(&1, fn key -> named[key] end)

    ctx = %{
      callers: callers,
      flows: flows,
      by_id: by_id,
      loose: loose(flows, by_id),
      lineage: lineage
    }

    Map.new(classes, fn {class, {constructors, handing}} ->
      {class, find_one({class, constructors, handing}, lineage.(class), ctx)}
    end)
  end

  @doc "The class and those above it, as far as they are known; `find` gives a class by its key."
  @spec lineage(String.t(), (String.t() -> Element.t() | nil)) :: [String.t()]
  def lineage(class, find), do: lineage(class, find, 0)

  defp lineage(class, find, depth) do
    case depth < 64 && find.(class) do
      %Element{type: "unit", attributes: %{"above" => above}} ->
        [class | above]

      %Element{type: "unit", attributes: %{"super" => super}} ->
        [class | lineage(super, find, depth + 1)]

      _ ->
        [class]
    end
  end

  @doc "The element without what analyzers left in it for the steps that settle the map."
  @spec without_helpers(Element.t()) :: Element.t()
  def without_helpers(%Element{attributes: %{"control_flow" => %{} = flow} = a} = e)
      when is_map_key(flow, "thrown") or is_map_key(flow, "platform") or
             is_map_key(flow, "results") do
    flow = Map.drop(flow, ["thrown", "platform", "results"])
    without_helpers(%{e | attributes: %{a | "control_flow" => flow}})
  end

  def without_helpers(%Element{attributes: attributes} = e)
      when is_map_key(attributes, "above") or is_map_key(attributes, "errors_from") or
             is_map_key(attributes, "result_used"),
      do: %{e | attributes: Map.drop(attributes, ["above", "errors_from", "result_used"])}

  def without_helpers(element), do: element

  defp find_one({class, constructors, handing}, lineage, ctx) do
    created =
      for constructor <- constructors,
          {from, link} <- Map.get(ctx.callers, constructor, []),
          not below?(ctx.by_id[from], class, ctx),
          uniq: true,
          do: {from, link}

    kept? = Enum.any?(created, fn {from, link} -> kept?(ctx.flows[from], link, ctx.by_id) end)
    out = for {from, link} <- created, created_out?(ctx, from, link, lineage), do: from
    start = Enum.uniq(out ++ handing ++ if(kept?, do: ctx.loose, else: []))
    up(start, MapSet.new(start), lineage, ctx)
  end

  # The constructor of an error calls that of the class above it, which creates none.
  defp below?(%{attributes: %{"kind" => "constructor"}, parent: parent}, class, ctx),
    do: class in ctx.lineage.(ctx.by_id[parent].key)

  defp below?(_method, _class, _ctx), do: false

  defp up([], seen, _lineage, _ctx), do: seen

  defp up([id | rest], seen, lineage, ctx) do
    new =
      for {from, link} <- Map.get(ctx.callers, id, []),
          from not in seen,
          comes_out?(ctx, from, link, lineage),
          uniq: true,
          do: from

    up(new ++ rest, Enum.into(new, seen), lineage, ctx)
  end

  # Whether an error of the called method comes out of the calling one.
  defp comes_out?(ctx, from, link, lineage) do
    case at(ctx.flows[from], link, ctx.by_id) do
      [] -> true
      nodes -> not Enum.all?(nodes, &stopped?(ctx.flows[from], &1, lineage))
    end
  end

  # The same for one that the method creates: it leaves where it is thrown.
  defp created_out?(ctx, from, link, lineage) do
    flow = ctx.flows[from]

    case at(flow, link, ctx.by_id) do
      [] ->
        true

      nodes ->
        Enum.any?(nodes, fn i ->
          throws = Map.get(flow.thrown_at, i, [])
          throws == [] or not Enum.all?(throws, &stopped?(flow, &1, lineage))
        end)
    end
  end

  # Whether the method does something else with an error than to throw it.
  defp kept?(flow, link, by_id),
    do: flow |> at(link, by_id) |> Enum.any?(&(not is_map_key(flow.thrown_at, &1)))

  defp at(nil, _link, _by_id), do: []
  defp at(_flow, nil, _by_id), do: []
  defp at(_flow, %Link{type: "publishes"} = link, _by_id), do: link.attributes["nodes"] || []
  defp at(flow, %Link{to: to}, by_id), do: Map.get(flow.at, by_id[to].key, [])

  ## The code of a method

  # Of each method that calls, whose handlers may stop an error or that creates
  # one: the nodes by what they call, and what its throws and handlers do.
  defp flows(edges, by_id) do
    for {from, _to, %Link{}} <- edges,
        reduce: %{} do
      flows when is_map_key(flows, from) -> flows
      flows -> Map.put(flows, from, flow(by_id[from]))
    end
  end

  defp flow(%{attributes: %{"control_flow" => %{"truncated" => false} = flow}}) do
    if flow["regions"] == [] and not is_map_key(flow, "thrown"), do: nil, else: read(flow)
  end

  defp flow(_method), do: nil

  defp read(%{"nodes" => nodes, "edges" => edges, "regions" => regions} = flow) do
    indexed = Enum.with_index(nodes)

    values =
      for %{"node" => i, "value" => value} <- flow["thrown"] || [], v <- each(value), do: {i, v}

    nodes = List.to_tuple(nodes)
    {created, given} = Enum.split_with(values, &created?(&1, nodes))
    known = MapSet.new(values, &elem(&1, 0))

    # A throw of what a handler caught.
    again = for {%{"kind" => "throw"}, i} <- indexed, i not in known, do: i
    back = Enum.group_by(edges, & &1["to"], & &1["from"])
    inside = for %{"handler" => h, "nodes" => ns} <- regions, i <- ns, do: {h, i}
    back = Enum.reduce(inside, back, fn {h, i}, back -> Map.update(back, h, [i], &[i | &1]) end)
    users = for {node, i} <- indexed, used <- used(node), do: {used, i}

    %{
      at: indexed |> Enum.flat_map(&called/1) |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)),
      lambdas: for({%{"lambda" => true}, i} <- indexed, into: MapSet.new(), do: i),
      users: Enum.group_by(users, &elem(&1, 0), &elem(&1, 1)),
      thrown_at: Enum.group_by(created, fn {_i, %{"node" => n}} -> n end, &elem(&1, 0)),
      # What a call gave may be an error that a handler here was to stop.
      open?: given != [],
      given?: Enum.any?(given, &elsewhere?(&1, nodes)),
      again: reach(again, MapSet.new(again), back),
      regions: for(r <- regions, do: {r["exception"], r["handler"], MapSet.new(r["nodes"])})
    }
  end

  defp each(%{"one_of" => values}), do: Enum.flat_map(values, &each/1)
  defp each(value), do: [value]

  defp created?({_i, %{"node" => n}}, nodes) when is_integer(n),
    do:
      match?(%{"kind" => "create"}, elem(nodes, n)) or
        match?(%{"constructor" => true}, elem(nodes, n))

  defp created?(_thrown, _nodes), do: false

  # Whether the value may come from another method than those that it calls.
  defp elsewhere?({_i, %{"node" => n}}, nodes) when is_integer(n),
    do: elem(nodes, n)["kind"] != "call"

  defp elsewhere?(_thrown, _nodes), do: true

  defp called({node, i}) do
    for key <- [node["method"] | List.wrap(node["handed"])], is_binary(key), do: {key, i}
  end

  defp used(node) do
    for %{"node" => i} <- List.wrap(node["from"]) ++ [node["on"]], do: i
  end

  defp loose(flows, by_id) do
    for({id, %{given?: true}} <- flows, do: id) ++
      for {id, %{type: "function", attributes: %{"control_flow" => %{"thrown" => _}}} = m} <-
            by_id,
          not is_map_key(flows, id),
          match?(%{given?: true}, flow(m)),
          do: id
  end

  # Whether a handler of the method stops the error at a node. That of a lambda
  # may come at each node that uses it.
  defp stopped?(%{open?: true}, _i, _lineage), do: false

  defp stopped?(flow, i, lineage) do
    ends =
      if i in flow.lambdas,
        do: reach(Map.get(flow.users, i, []), MapSet.new([i]), flow.users),
        else: [i]

    Enum.all?(ends, &stopped_by?(flow.regions, &1, lineage, flow.again))
  end

  # The regions are in the order in which the language looks for a handler. One
  # that throws the error again leaves it to those round the handler.
  defp stopped_by?([], _i, _lineage, _again), do: false

  defp stopped_by?([{exception, handler, nodes} | rest], i, lineage, again) do
    cond do
      i not in nodes or not catches?(exception, lineage) -> stopped_by?(rest, i, lineage, again)
      handler in again -> stopped_by?(rest, handler, lineage, again)
      true -> true
    end
  end

  defp catches?(exception, lineage), do: exception in ["any" | lineage]

  defp reach([], seen, _next), do: seen

  defp reach([i | rest], seen, next) do
    new = for j <- Map.get(next, i, []), j not in seen, uniq: true, do: j
    reach(new ++ rest, seen |> MapSet.put(i) |> then(&Enum.into(new, &1)), next)
  end
end
