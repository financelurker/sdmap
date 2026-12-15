# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.Query.Index do
  @moduledoc """
  The elements and links of a map, indexed for `SdmCore.Query`, so that a
  question costs about as much as its answer and not as much as the map.

  One index serves every visibility level: each element carries the rank
  of the least restrictive level at which `SdmCore.Build.filter/4` shows it
  (filtering is monotonic: a more permissive level shows a superset), and
  every lookup takes the rank asked for (`at/2`) and leaves out elements
  above it and links to them. So the map server (`SdmCore.MapServer`) keeps
  one index for all levels.

  The rows live in a protected ETS table owned by the process that built
  the index; lookups from other processes copy only the rows they read, so
  many questions can be answered at once. The table is only ever read by
  key, never listed, so its internal order cannot reach a result. Lists in
  rows are in a fixed order (see `t:t/0`), so the same elements and links
  give the same answers, in whatever order they come.
  """

  alias SdmSdk.{Element, Link}

  @enforce_keys [:table, :rank, :ids, :search]
  defstruct @enforce_keys

  @typedoc """
    * `table`: the ETS table with the rows:
      * `{{:e, id}, {element, rank}}`,
      * `{{:out, id}, links}` and `{{:in, id}, links}`: links from and to
        the element, sorted by `from`, `type` and `to`,
      * `{{:ref, kind, value}, ids}` for `kind` `:type_key` (`TYPE:KEY`),
        `:key` and `:name`, ids sorted by key and id,
      * `{{:calls, id}, links}`: `calls` links from the element, in the
        order `SdmCore.Query.chain/4` follows them,
      * `{{:uses, id}, links}`: realization links with role `out` from the
        element, by type, key of the contract and its id,
      * `{{:offered, id}, links}`: realization links with role `in` to the
        contract, sorted as `out`,
      * `{{:overriders, id}, ids}`: the methods with an `overrides` link to
        the method,
      * `{{:contract, contract_id}, ids}`: contracts of the contract id,
        sorted by id,
      * `{:entries, entries}`: every entry of `SdmCore.Query.entries/4`
        with the ids of its methods, sorted;
    * `rank`: the rank of the level asked for (see `at/2`);
    * `ids`: all ids, sorted, for prefix lookups;
    * `search`: the lowercase keys and names of all elements in one binary,
      the offset where each element's part starts, and for each element
      `{id, key, type, rank, lowercase key, lowercase name}`, all sorted by
      key and id, for `find`.
  """
  @type t :: %__MODULE__{
          table: :ets.tid(),
          rank: non_neg_integer(),
          ids: tuple(),
          search: {binary(), tuple(), tuple()}
        }

  @realization SdmSpec.Contract.realization_links()
  @entry_types ~w(operation channel trigger)

  # Separates the texts in the search binary; a term that contains it
  # matches nothing, since no key or name holds it.
  @separator <<0>>

  @doc """
  Indexes elements and links. `rank_of` gives the rank of each element
  (see the module documentation); without it, all elements are visible at
  rank 0. The index answers at rank 0 until `at/2` picks another.
  """
  @spec new([Element.t()], [Link.t()], (String.t() -> non_neg_integer())) :: t()
  def new(elements, links, rank_of \\ fn _id -> 0 end) when is_function(rank_of, 1) do
    elements = sorted(elements, & &1.id)
    links = sorted(links, &{&1.from, &1.type, &1.to})
    by_id = Map.new(elements, &{&1.id, &1})
    known = Enum.filter(links, &(Map.has_key?(by_id, &1.from) and Map.has_key?(by_id, &1.to)))

    rows = [
      for(e <- elements, do: {{:e, e.id}, {e, rank_of.(e.id)}}),
      groups(:out, Enum.group_by(links, & &1.from)),
      groups(:in, Enum.group_by(links, & &1.to)),
      refs(elements),
      chain(elements, known, by_id),
      {:entries, entries(elements, known, by_id)},
      {:entry_links, Enum.filter(links, &(&1.type in ["exposes", "listens", "handles"]))}
    ]

    table = :ets.new(__MODULE__, [:set, :protected, read_concurrency: true])
    :ets.insert(table, List.flatten(rows))

    %__MODULE__{
      table: table,
      rank: 0,
      ids: elements |> Enum.map(& &1.id) |> List.to_tuple(),
      search: elements |> Enum.sort_by(&{&1.key, &1.id}) |> search(rank_of)
    }
  end

  # The list itself if it is already sorted by `key`, as a map's elements
  # and links are; sorted otherwise.
  defp sorted(list, key) do
    keys = Enum.map(list, key)
    if keys == Enum.sort(keys), do: list, else: Enum.sort_by(list, key)
  end

  defp chain(elements, known, by_id) do
    key = fn id -> by_id[id].key end

    [
      groups(
        :calls,
        known
        |> Enum.filter(&(&1.type == "calls"))
        |> Enum.group_by(& &1.from)
        |> Map.new(fn {from, ls} -> {from, Enum.sort_by(ls, &call_rank(&1, key))} end)
      ),
      groups(
        :uses,
        known
        |> Enum.filter(&(role(&1) == :out))
        |> Enum.group_by(& &1.from)
        |> Map.new(fn {from, ls} -> {from, Enum.sort_by(ls, &{&1.type, key.(&1.to), &1.to})} end)
      ),
      groups(
        :offered,
        known |> Enum.filter(&(role(&1) == :in)) |> Enum.group_by(& &1.to)
      ),
      groups(
        :overriders,
        known |> Enum.filter(&(&1.type == "overrides")) |> Enum.group_by(& &1.to, & &1.from)
      ),
      groups(
        :contract,
        for(e <- elements, SdmSpec.Contract.concept(e.type) != nil, do: e)
        |> Enum.group_by(&contract_id/1, & &1.id)
      )
    ]
  end

  defp groups(kind, groups), do: for({id, list} <- groups, do: {{kind, id}, list})

  defp refs(elements) do
    rows =
      elements
      |> Enum.flat_map(fn e ->
        [{{:type_key, e.type <> ":" <> e.key}, e}, {{:key, e.key}, e}, {{:name, e.name}, e}]
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for {{kind, value}, es} <- rows do
      {{:ref, kind, value}, es |> Enum.sort_by(&{&1.key, &1.id}) |> Enum.map(& &1.id)}
    end
  end

  defp role(link), do: @realization |> Map.get(link.type, {nil, nil}) |> elem(1)

  defp call_rank(link, key) do
    case Map.get(link.attributes, "order") do
      n when is_integer(n) -> {0, n, "", link.to}
      _ -> {1, 0, key.(link.to), link.to}
    end
  end

  @doc "The contract id of a contract element (its id if it has none)."
  @spec contract_id(Element.t()) :: String.t()
  def contract_id(element), do: get_in(element.attributes, ["contract", "id"]) || element.id

  # Entries with the ids of their methods (sorted by key and id, unique).
  defp entries(elements, links, by_id) do
    methods =
      for l <- links, Map.has_key?(@realization, l.type), reduce: %{} do
        acc -> Map.update(acc, l.to, [l.from], &[l.from | &1])
      end

    elements
    |> Enum.filter(&(&1.type in @entry_types))
    |> Enum.sort_by(&{&1.type, &1.key, &1.id})
    |> Enum.map(fn e ->
      ids =
        methods
        |> Map.get(e.id, [])
        |> Enum.uniq()
        |> Enum.sort_by(&{by_id[&1].key, &1})

      {e.id, ids}
    end)
  end

  defp search(elements, rank_of) do
    {parts, starts, infos, _offset} =
      Enum.reduce(elements, {[], [], [], 0}, fn e, {parts, starts, infos, offset} ->
        key = String.downcase(e.key)
        name = String.downcase(e.name)
        part = [key, @separator, name, @separator]
        info = {e.id, e.key, e.type, rank_of.(e.id), key, name}
        {[part | parts], [offset | starts], [info | infos], offset + IO.iodata_length(part)}
      end)

    {parts |> Enum.reverse() |> IO.iodata_to_binary(),
     starts |> Enum.reverse() |> List.to_tuple(), infos |> Enum.reverse() |> List.to_tuple()}
  end

  @doc "The same index, answering at another rank."
  @spec at(t(), non_neg_integer()) :: t()
  def at(index, rank), do: %{index | rank: rank}

  @doc "Removes the index's table. The index cannot be used afterwards."
  @spec delete(t()) :: :ok

  def delete(%__MODULE__{table: table}) do
    :ets.delete(table)
    :ok
  end

  @doc "The visible element with this id, or `nil`."
  @spec element(t(), String.t()) :: Element.t() | nil
  def element(%__MODULE__{rank: rank} = index, id) do
    case lookup(index, {:e, id}, nil) do
      {e, r} when r <= rank -> e
      _ -> nil
    end
  end

  @doc "Whether the element with this id is visible."
  @spec visible?(t(), String.t()) :: boolean()
  def visible?(index, id), do: element(index, id) != nil

  @doc "The visible elements with these ids, in their order."
  @spec elements(t(), [String.t()]) :: [Element.t()]
  def elements(index, ids) do
    for id <- ids, e = element(index, id), e != nil, do: e
  end

  @doc "All visible elements, sorted by id."
  @spec all(t()) :: [Element.t()]
  def all(%__MODULE__{ids: ids} = index), do: elements(index, Tuple.to_list(ids))

  @doc "All links between visible elements, sorted by `from`, `type` and `to`."
  @spec all_links(t()) :: [Link.t()]
  def all_links(%__MODULE__{ids: ids} = index) do
    for id <- Tuple.to_list(ids), visible?(index, id), l <- links(index, :out, id), do: l
  end

  @doc """
  The links of a kind of row (`:out`, `:in`, `:calls`, `:uses`,
  `:offered`) for an element, in the row's order, without links to or from
  elements that are not visible.
  """
  @spec links(t(), :out | :in | :calls | :uses | :offered, String.t()) :: [Link.t()]
  def links(index, kind, id) do
    for l <- lookup(index, {kind, id}, []),
        visible?(index, l.from) and visible?(index, l.to),
        do: l
  end

  @doc """
  The ids of the visible methods that override the method `id` directly
  (`overrides` links to it), in no particular order.
  """
  @spec overriders(t(), String.t()) :: [String.t()]
  def overriders(index, id) do
    if visible?(index, id),
      do: for(from <- lookup(index, {:overriders, id}, []), visible?(index, from), do: from),
      else: []
  end

  @doc """
  The visible elements a reference of a kind (`:type_key`, `:key`,
  `:name`) names, sorted by key and id.
  """
  @spec refs(t(), :type_key | :key | :name, String.t()) :: [Element.t()]
  def refs(index, kind, value), do: elements(index, lookup(index, {:ref, kind, value}, []))

  @doc "The visible contracts with this contract id, sorted by id."
  @spec contracts(t(), String.t()) :: [Element.t()]
  def contracts(index, contract_id),
    do: elements(index, lookup(index, {:contract, contract_id}, []))

  @doc """
  The visible entries (see `SdmCore.Query.entries/4`), sorted by type, key
  and id, each with its visible methods.
  """
  @spec entries(t()) :: [%{element: Element.t(), methods: [Element.t()]}]
  def entries(index) do
    for {id, methods} <- lookup(index, :entries, []),
        e = element(index, id),
        e != nil,
        do: %{element: e, methods: elements(index, methods)}
  end

  @doc """
  The `exposes`, `listens` and `handles` links between visible elements,
  sorted by `from`, `type` and `to`: what a sequence diagram starts from.
  """
  @spec entry_links(t()) :: [Link.t()]
  def entry_links(index) do
    for l <- lookup(index, :entry_links, []),
        visible?(index, l.from) and visible?(index, l.to),
        do: l
  end

  defp lookup(%__MODULE__{table: table}, key, default) do
    case :ets.lookup(table, key) do
      [{_, value}] -> value
      [] -> default
    end
  end

  @doc """
  The visible elements whose lowercase key or name contains `needle`
  (already lowercase), of one of `types` (all if empty), as
  `{id, key, lowercase key, lowercase name}`, sorted by key and id.
  Elements are not read, so that a term that matches much of the map stays
  cheap.
  """
  @spec candidates(t(), String.t(), [String.t()]) ::
          [{String.t(), String.t(), String.t(), String.t()}]
  def candidates(%__MODULE__{search: {blob, starts, infos}, rank: rank}, needle, types) do
    keep? = fn {_id, _key, type, r, _lk, _ln} -> r <= rank and (types == [] or type in types) end

    positions =
      cond do
        String.contains?(needle, @separator) ->
          []

        needle == "" ->
          Enum.to_list(0..(tuple_size(infos) - 1)//1)

        # A short term matches nearly everywhere; testing each element
        # is cheaper than listing every match.
        byte_size(needle) < 3 ->
          scan(infos, :binary.compile_pattern(needle))

        true ->
          blob
          |> :binary.matches(needle)
          |> Enum.map(fn {pos, _} -> owner(starts, pos, 0, tuple_size(starts) - 1) end)
          |> Enum.dedup()
      end

    for i <- positions,
        {id, key, _, _, lk, ln} = info = elem(infos, i),
        keep?.(info),
        do: {id, key, lk, ln}
  end

  defp scan(infos, pattern) do
    for i <- 0..(tuple_size(infos) - 1)//1,
        {_, _, _, _, lk, ln} = elem(infos, i),
        :binary.match(lk, pattern) != :nomatch or :binary.match(ln, pattern) != :nomatch,
        do: i
  end

  # The index of the last start at or before pos (binary search).
  defp owner(_starts, _pos, low, high) when low >= high, do: low

  defp owner(starts, pos, low, high) do
    mid = div(low + high + 1, 2)

    if elem(starts, mid) <= pos,
      do: owner(starts, pos, mid, high),
      else: owner(starts, pos, low, mid - 1)
  end

  @doc "The visible elements whose id starts with `prefix`, sorted by id."
  @spec with_id_prefix(t(), String.t()) :: [Element.t()]
  def with_id_prefix(%__MODULE__{ids: ids} = index, prefix) do
    first = lower_bound(ids, prefix, 0, tuple_size(ids))

    matching =
      first
      |> Stream.iterate(&(&1 + 1))
      |> Stream.take_while(&(&1 < tuple_size(ids) and String.starts_with?(elem(ids, &1), prefix)))
      |> Enum.map(&elem(ids, &1))

    elements(index, matching)
  end

  defp lower_bound(_ids, _value, low, high) when low >= high, do: low

  defp lower_bound(ids, value, low, high) do
    mid = div(low + high, 2)

    if elem(ids, mid) < value,
      do: lower_bound(ids, value, mid + 1, high),
      else: lower_bound(ids, value, low, mid)
  end
end
