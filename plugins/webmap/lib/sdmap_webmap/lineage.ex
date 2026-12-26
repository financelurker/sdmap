# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Lineage do
  @moduledoc """
  The data flow of the map's data elements, for the details panel of the
  web map: for each dataset, channel, contract operation and message, the
  methods that produce it and those that consume it, each with the entry
  points (see `SdmapUml.Sequence.entry_points/2`) it is reached from and the
  chain of calls from the entry's method down to it.

  Which side a link is on:

    * a dataset: `writes` produce, `reads` consume;
    * a channel: `publishes` produce, `listens` and `handles` consume;
    * an operation: `requests` produce (the callers), `exposes` consume
      (the methods that serve it);
    * a message (a data element that a contract `carries`): the request
      is produced by the contract's producers and consumed by its
      consumers, a response (link attribute `role` `response`) the other
      way round.

  A `reads` item also says how the method reaches the table: directly
  (the query names it, or the link has no `via`), through joins (`via`,
  each as `Entity.path` with the entity's simple name), or both (link
  attribute `named`).

  An entry whose link names the calls that serve it, by method (attribute
  `calls`, for methods that serve several entries in branches of their
  own), reaches down from each method it names only through the calls it
  names, and is not listed as served by a method it names for another
  entry element of that method.

  The chains follow `calls` links backwards, also from a method to the
  methods that implement it, or where that is known, those that the calls
  reach (dispatch, see `SdmapReach.Dispatch.followed/4`): a breadth first search, callers
  in the order of their ids, so that each entry is reached by a shortest
  chain, the same in every build. It goes at most 12 calls up and stops
  after 50 entries for a method; a method that no entry reaches is
  listed with no entry.
  """

  alias SdmapSdk.{Element, Link}

  @max_depth 12
  @max_entries 50
  @entry_links ["exposes", "listens", "handles"]

  @typedoc """
  One producer or consumer: the link that makes it one, the method, the
  entry element it is reached from (`nil` if none), the methods from the
  entry's method down to `method`, and for a `reads` link how it reaches
  the table (`nil` for other links).
  """
  @type item :: %{
          link: String.t(),
          method: String.t(),
          entry: String.t() | nil,
          chain: [String.t()],
          access: access() | nil
        }

  @typedoc "How a `reads` link reaches its table: directly, through joins, or both."
  @type access :: %{direct: boolean(), via: [String.t()]}

  @typedoc """
  The data flow of an element: its producers and consumers, and whether
  either was cut at the limits.
  """
  @type flow :: %{produced: [item()], consumed: [item()], truncated: boolean()}

  @produce %{
    "writes" => true,
    "reads" => false,
    "publishes" => true,
    "listens" => false,
    "handles" => false,
    "requests" => true,
    "exposes" => false
  }

  @doc """
  The data flow of each data element that a link of `links` produces or
  consumes, by element id. `implementations` maps a method's id to the
  methods that implement it, `reached` holds what dispatched calls reach
  (`SdmapReach.Dispatch.reached/2`).
  """
  @spec flows(
          [Element.t()],
          [Link.t()],
          %{String.t() => [Element.t()]},
          %{{String.t(), String.t()} => [String.t()]}
        ) :: %{String.t() => flow()}
  def flows(elements, links, implementations, reached \\ %{}) do
    by_id = Map.new(elements, &{&1.id, &1})

    direct =
      for %Link{type: type, from: from, to: to} = l <- links,
          Map.has_key?(@produce, type),
          match?(%Element{type: "function"}, by_id[from]),
          Map.has_key?(by_id, to),
          do: {to, @produce[type], type, from, access(l)}

    carried =
      for %Link{type: "carries", from: contract, to: message} = l <- links,
          Map.has_key?(by_id, message),
          {^contract, produce, type, method, _} <- direct,
          do: {message, if(response?(l), do: not produce, else: produce), type, method, nil}

    pairs = Enum.uniq(direct ++ carried)
    callers = callers(links, by_id, implementations, reached)
    entries = entries(elements, links)
    methods = pairs |> Enum.map(&elem(&1, 3)) |> Enum.uniq() |> Enum.sort()
    reached = Map.new(methods, &{&1, upward(&1, callers, entries)})

    pairs
    |> Enum.group_by(&elem(&1, 0))
    |> Map.new(fn {id, list} -> {id, flow(id, list, reached, entries, by_id)} end)
  end

  defp response?(%Link{attributes: %{"role" => "response"}}), do: true
  defp response?(_link), do: false

  # How a `reads` link reaches its table.
  defp access(%Link{type: "reads", attributes: attrs}) do
    via =
      for %{"entity" => entity, "path" => path} <- List.wrap(attrs["via"]),
          do: simple_name(entity) <> "." <> path

    %{direct: via == [] or attrs["named"] == true, via: via}
  end

  defp access(_link), do: nil

  defp simple_name(class), do: class |> String.split(".") |> List.last()

  defp flow(id, list, reached, {_by_method, only}, by_id) do
    items =
      for {_id, produce, type, method, access} <- list,
          {entry, chain} <- elem(reached[method], 0),
          # Another branch of the method serves another entry.
          not (type in @entry_links and entry != id and
                 Map.has_key?(Map.get(only, {entry, hd(chain)}, %{}), method)),
          do: {produce, %{link: type, method: method, entry: entry, chain: chain, access: access}}

    side = fn p ->
      items
      |> Enum.filter(&(elem(&1, 0) == p))
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()
      |> Enum.sort_by(&sort_key(&1, by_id))
    end

    truncated = Enum.any?(list, fn {_, _, _, m, _} -> elem(reached[m], 1) end)
    %{produced: side.(true), consumed: side.(false), truncated: truncated}
  end

  defp sort_key(item, by_id) do
    entry = item.entry && by_id[item.entry]

    {entry == nil, entry && entry.name, item.entry, length(item.chain), item.chain, item.link,
     item.access}
  end

  # For each method, the methods that call it: also through dispatch, the
  # callers of a method it implements. Each list sorted.
  defp callers(links, by_id, implementations, reached) do
    code? = &match?(%{attributes: %{"control_flow" => %{}}}, by_id[&1])

    for %Link{type: "calls", from: f, to: t} = l <- links,
        below = Enum.map(Map.get(implementations, t, []), & &1.id),
        to <- SdmapReach.Dispatch.followed(l, reached[{f, t}], below, code?),
        reduce: %{} do
      acc -> Map.update(acc, to, [f], &[f | &1])
    end
    |> Map.new(fn {id, fs} -> {id, fs |> Enum.uniq() |> Enum.sort()} end)
  end

  # The entry elements of each method that serves one, sorted by id, and
  # the calls that serve an entry where its link names them (by method), by
  # entry and its method.
  defp entries(elements, links) do
    points = SdmapUml.Sequence.entry_points(elements, links)

    by_method =
      points
      |> Enum.group_by(& &1.method.id, & &1.element.id)
      |> Map.new(fn {m, es} -> {m, es |> Enum.uniq() |> Enum.sort()} end)

    only =
      for %{calls: calls} = p <- points,
          is_map(calls),
          into: %{},
          do: {{p.element.id, p.method.id}, Map.new(calls, fn {m, cs} -> {m, MapSet.new(cs)} end)}

    {by_method, only}
  end

  # Whether an entry of method `m` reaches down `chain`: from each method
  # its link names, through a call it names.
  defp serves?(only, entry, m, chain) do
    case only[{entry, m}] do
      nil ->
        true

      calls ->
        chain
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.all?(fn [a, b] -> not Map.has_key?(calls, a) or MapSet.member?(calls[a], b) end)
    end
  end

  # The entries that reach `method`, each by a shortest chain of calls
  # (from the entry's method down to `method`), and whether the search
  # was cut at the limits. Without any: one with no entry.
  defp upward(method, callers, entries) do
    {found, cut} = search([method], %{method => nil}, 0, callers, entries, [])

    case found do
      [] -> {[{nil, [method]}], cut}
      _ -> {found, cut}
    end
  end

  defp search([], _parent, _depth, _callers, _entries, found), do: {Enum.reverse(found), false}

  defp search(level, parent, depth, callers, {by_method, only} = entries, found) do
    found =
      for m <- level,
          e <- Map.get(by_method, m, []),
          chain = chain(m, parent),
          serves?(only, e, m, chain),
          reduce: found,
          do: (acc -> [{e, chain} | acc])

    next =
      for m <- level,
          c <- Map.get(callers, m, []),
          not Map.has_key?(parent, c),
          uniq: true,
          do: {c, m}

    cond do
      length(found) >= @max_entries ->
        {found |> Enum.reverse() |> Enum.take(@max_entries), true}

      depth >= @max_depth ->
        {Enum.reverse(found), next != []}

      true ->
        # The first caller found names the parent: callers in order.
        parent = Enum.reduce(next, parent, fn {c, m}, acc -> Map.put_new(acc, c, m) end)
        level = next |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
        search(level, parent, depth + 1, callers, entries, found)
    end
  end

  # The methods from `m` down to where the search started.
  defp chain(nil, _parent), do: []
  defp chain(m, parent), do: [m | chain(parent[m], parent)]
end
