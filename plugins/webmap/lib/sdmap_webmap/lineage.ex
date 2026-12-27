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

  The chains follow `calls` links backwards, also from a method to those
  that a dispatched call of it runs, and from code that intercepts a place,
  such as an aspect or a filter, to what sets it off
  (`SdmapReach.Interceptions`). See `SdmapReach.Origins`: each entry
  is reached by a shortest chain that serves it, the same in every build.
  They go at most 12 calls up and to the 50 nearest entries of a method; a
  method that no entry reaches is listed with no entry.
  """

  alias SdmapReach.{CallTargets, Interceptions, Origins}
  alias SdmapSdk.{Element, Link}

  @limits %{entries: 50, depth: 12, waiting: 1000}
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
  the limits left out an entry of either.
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
  consumes, by element id; `targets` is what the calls of the map run.
  """
  @spec flows([Element.t()], [Link.t()], CallTargets.t()) :: %{String.t() => flow()}
  def flows(elements, links, targets) do
    by_id = Map.new(elements, &{&1.id, &1})

    direct =
      for %Link{type: type, from: from, to: to} = l <- links,
          Map.has_key?(@produce, type),
          match?(%Element{type: "function"}, by_id[from]),
          Map.has_key?(by_id, to),
          do: {to, @produce[type], type, from, access(l)}

    by_contract = Enum.group_by(direct, &elem(&1, 0))

    carried =
      for %Link{type: "carries", from: contract, to: message} = l <- links,
          Map.has_key?(by_id, message),
          {_contract, produce, type, method, _} <- Map.get(by_contract, contract, []),
          do: {message, if(response?(l), do: not produce, else: produce), type, method, nil}

    pairs = Enum.uniq(direct ++ carried)
    places = Interceptions.places(by_id, links)
    entries = entries(elements, links, places)
    named = for %{calls: %{}} = e <- entries, into: %{}, do: {{e.entry, e.method}, e.calls}
    methods = pairs |> Enum.map(&elem(&1, 3)) |> Enum.uniq()

    origins =
      Origins.find(methods, CallTargets.steps(targets, links, by_id, places), entries, @limits)

    pairs
    |> Enum.group_by(&elem(&1, 0))
    |> Map.new(fn {id, list} -> {id, flow(id, list, origins, named, by_id)} end)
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

  # `named`: the calls that serve an entry, where its link names them, by
  # the entry and its method.
  defp flow(id, list, origins, named, by_id) do
    items =
      for {_id, produce, type, method, access} <- list,
          %{entry: entry, chain: chain} <- found(origins[method], method),
          # Another branch of the method serves another entry.
          not (type in @entry_links and entry != id and
                 Map.has_key?(Map.get(named, {entry, hd(chain)}, %{}), method)),
          do: {produce, %{link: type, method: method, entry: entry, chain: chain, access: access}}

    side = fn p ->
      items
      |> Enum.filter(&(elem(&1, 0) == p))
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()
      |> Enum.sort_by(&sort_key(&1, by_id))
    end

    truncated = Enum.any?(list, fn {_, _, _, m, _} -> origins[m].cut end)
    %{produced: side.(true), consumed: side.(false), truncated: truncated}
  end

  # A method that no entry reaches is listed on its own.
  defp found(%{found: []}, method), do: [%{entry: nil, chain: [method]}]
  defp found(%{found: found}, _method), do: found

  defp sort_key(item, by_id) do
    entry = item.entry && by_id[item.entry]

    {entry == nil, entry && entry.name, item.entry, length(item.chain), item.chain, item.link,
     item.access}
  end

  # The entries with the methods that serve them, and with the code that
  # intercepts them, such as a filter.
  defp entries(elements, links, places) do
    points = SdmapUml.Sequence.entry_points(elements, links)

    served =
      for p <- points,
          do: %{entry: p.element.id, method: p.method.id, calls: if(is_map(p.calls), do: p.calls)}

    intercepted =
      for id <- points |> Enum.map(& &1.element.id) |> Enum.uniq(),
          code <- Map.get(places.entered, id, []),
          do: %{entry: id, method: code, calls: nil}

    served ++ intercepted
  end
end
