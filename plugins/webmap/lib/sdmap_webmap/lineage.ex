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
  names.

  The chains follow `calls` links backwards, also from a method to those
  that a dispatched call of it runs, from code that intercepts a place,
  such as an aspect or a filter, to what sets it off, and from code that
  receives a contract, such as an event, to the code that sends to it (see
  `SdmapReach.Chains`). Each entry is reached by a shortest chain that serves
  it, the same in every build. Each element has all its entries, up to
  #{20_000}. A method that no entry reaches is listed with no entry.
  """

  alias SdmapReach.{CallTargets, Chains, Origins}
  alias SdmapSdk.{Element, Link}

  @most 20_000
  @offers ["exposes", "listens", "handles"]

  @typedoc """
  One producer or consumer: the link that makes it one, the method, the
  entry element it is reached from (`nil` if none), the methods from the
  entry's method down to `method`, with the contracts between them, each with
  whether the step to it is only possible, and for a `reads` link how it
  reaches the table (`nil` for other links).
  """
  @type item :: %{
          link: String.t(),
          method: String.t(),
          entry: String.t() | nil,
          chain: [{String.t(), boolean()}],
          access: access() | nil
        }

  @typedoc "How a `reads` link reaches its table: directly, through joins, or both."
  @type access :: %{direct: boolean(), via: [String.t()]}

  @typedoc """
  The data flow of an element: its producers and consumers, and the limit
  if that left out an entry of either.
  """
  @type flow :: %{
          produced: [item()],
          consumed: [item()],
          limit: pos_integer() | nil
        }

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
  consumes, by element id; `targets` is what the calls of the map run.
  """
  @spec flows([Element.t()], [Link.t()], CallTargets.t()) :: %{String.t() => flow()}
  def flows(elements, links, targets) do
    {targets, elements, links, of} = CallTargets.apart(targets, elements, links)
    by_id = Map.new(elements, &{&1.id, &1})

    direct =
      for %Link{type: type, from: from, to: to} = l <- links,
          Map.has_key?(@produce, type),
          match?(%Element{type: "function"}, by_id[from]),
          Map.has_key?(by_id, to),
          do: {to, @produce[type], type, from, to, access(l)}

    by_contract = Enum.group_by(direct, &elem(&1, 0))

    carried =
      for %Link{type: "carries", from: contract, to: message} = l <- links,
          Map.has_key?(by_id, message),
          response <- SdmapSpec.Carries.responses(l.attributes),
          {_, produce, type, method, _, _} <- Map.get(by_contract, contract, []),
          do: {message, if(response, do: not produce, else: produce), type, method, contract, nil}

    pairs = Enum.uniq(direct ++ carried)
    points = entries(elements, links)
    served = MapSet.new(points, &{&1.method, &1.entry})
    chains = Chains.new(elements, links, targets, points)

    uses =
      for {id, produce, type, method, contract, access} <- pairs do
        at = if type in @offers, do: {method, contract}, else: Chains.at(chains, method, contract)
        {id, {produce, type, method, at, access}}
      end

    # A method that uses several contracts has the same entries for each.
    origins =
      for {_id, {_, type, _, at, _}} <- uses, type not in @offers, reduce: %{} do
        origins -> Map.put_new_lazy(origins, at, fn -> Origins.find(chains, at, @most) end)
      end

    of = {of, of |> Map.values() |> MapSet.new()}

    uses
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, list} -> {id, flow(list, origins, served, by_id, of)} end)
  end

  # How a `reads` link reaches its table.
  defp access(%Link{type: "reads", attributes: attrs}) do
    via =
      for %{"entity" => entity, "path" => path} <- List.wrap(attrs["via"]),
          do: simple_name(entity) <> "." <> path

    %{direct: via == [] or attrs["named"] == true, via: via}
  end

  defp access(_link), do: nil

  defp simple_name(class), do: class |> String.split(".") |> List.last()

  defp flow(list, origins, served, by_id, of) do
    items =
      for {produce, type, method, at, access} <- list |> Enum.uniq() |> Enum.sort(),
          %{entry: entry, chain: chain} <- found(type, method, at, origins, served),
          do: {produce, %{link: type, method: method, entry: entry, chain: chain, access: access}}

    items = of_methods(items, of)

    {items, more} = Enum.split(items, @most)
    cut? = more != [] or Enum.any?(list, &match?(%{cut: true}, origins[elem(&1, 3)]))
    sides = Enum.group_by(items, &elem(&1, 0), &elem(&1, 1))

    side =
      &(sides |> Map.get(&1, []) |> Enum.sort_by(fn i -> sort_key(i, by_id) end) |> Enum.dedup())

    %{produced: side.(true), consumed: side.(false), limit: if(cut?, do: @most)}
  end

  # The items with the methods in place of what they do for the constants of a call (`of`, see
  # `SdmapReach.CallTargets.apart/3`, with the methods): no entry leads to one only if none
  # leads to any of these.
  defp of_methods(items, {of, _several}) when of == %{}, do: items

  defp of_methods(items, {of, several}) do
    itself = &Map.get(of, &1, &1)

    items =
      for {produce, item} <- items do
        chain = for {id, possible} <- item.chain, do: {itself.(id), possible}
        {produce, %{item | method: itself.(item.method), chain: chain}}
      end

    set_off =
      for {produce, %{entry: entry} = item} when entry != nil <- items,
          into: MapSet.new(),
          do: {produce, item.link, item.method}

    items
    |> Enum.reject(fn {produce, item} ->
      item.entry == nil and item.method in several and
        {produce, item.link, item.method} in set_off
    end)
    |> Enum.uniq()
  end

  defp found(type, method, {_, contract} = at, _origins, served) when type in @offers,
    do: [%{entry: if(at in served, do: contract), chain: [{method, false}]}]

  # A method that no entry reaches is listed on its own.
  defp found(_type, method, at, origins, _served) do
    case origins[at].found do
      [] -> [%{entry: nil, chain: [{method, false}]}]
      found -> found
    end
  end

  defp sort_key(item, by_id) do
    entry = item.entry && by_id[item.entry]

    {entry == nil, entry && entry.name, item.entry, length(item.chain), item.chain, item.link,
     item.access}
  end

  # The entries with the methods that serve them.
  defp entries(elements, links) do
    for p <- SdmapUml.Sequence.entry_points(elements, links),
        do: %{entry: p.element.id, method: p.method.id, calls: p.calls}
  end
end
