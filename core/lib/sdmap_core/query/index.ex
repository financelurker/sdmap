# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Index do
  @moduledoc """
  The elements and links of a map, indexed for `SdmapCore.Query`, so that a
  question costs about as much as its answer and not as much as the map.

  The rows live in a protected ETS table owned by the process that built
  the index; lookups from other processes copy only the rows they read, so
  many questions can be answered at once. Or they live in files
  (`SdmapCore.Query.Index.Files`, see `open/2`), which `sdmap build` writes
  once so that a question without a server reads only its rows. The
  rows are only ever read by key, never listed, so their internal order
  cannot reach a result. Lists in
  rows are in a fixed order (see `t:t/0`), so the same elements and links
  give the same answers, in whatever order they come.
  """

  alias SdmapCore.Query.{Aspects, Dispatched, Steps, Ways}
  alias SdmapCore.Query.Index.Files
  alias SdmapReach.Surely
  alias SdmapSdk.Aspect
  alias SdmapSdk.Aspect.Index, as: Resolver
  alias SdmapSdk.{Element, Link}

  @enforce_keys [:table, :ids, :search]
  defstruct @enforce_keys ++ [cache: nil, brief: false]

  @typedoc """
    * `table`: the ETS table with the rows:
      * `{{:e, id}, element}`, and for one with a control flow
        `{{:brief, id}, element}` with an empty one (see `brief/1`),
      * `{{:out, id}, links}` and `{{:in, id}, links}`: links from and to
        the element, sorted by `from`, `type` and `to`,
      * `{{:ref, kind, value}, ids}` for `kind` `:type_key` (`TYPE:KEY`),
        `:key` and `:name`, ids sorted by key and id,
      * `{{:calls, id}, links}`: `calls` links from the element, in the
        order `SdmapCore.Query.chain/4` follows them,
      * `{{:uses, id}, links}`: realization links with role `out` from the
        element, by type, key of the contract and its id,
      * `{{:reads, id}, links}`: `reads` links from the element, by the key of the contract
        and its id,
      * `{{:steps, id}, links}`: the links along which
        `SdmapCore.Query.impact/4` goes on from code, in the order of the
        code (see `steps/2`), and `{{:going_on, id}, place}`: where among
        them code goes on to what it intercepts (see `going_on/2`),
      * `{{:round_calls, id}, links}`: what intercepts the calls of the
        method at its steps, by the key of the method they call (see
        `SdmapCore.Query.Aspects.round_calls/2`),
      * `{{:offered, id}, links}`: realization links with role `in` to the
        contract, sorted as `out`,
      * `{{:overriders, id}, ids}`: the methods with an `overrides` or
        `implements` link to the method,
      * `{{:reaches, from, to}, ids}`: the methods that the dispatched
        call of `to` in the method `from` may reach, where that is known
        (see `SdmapCore.Query.Dispatched`),
      * `{{:certain, from, to}, ids}`: the methods that such a call
        reaches for sure, where that is not the only one it may reach
        (see `SdmapReach.Dispatch.certain/2`),
      * `{{:object, from, to}, object}`: the object that a call is made on,
        where it decides whether the call passes a proxy (see
        `SdmapReach.Passing`),
      * `{{:contract, contract_id}, ids}`: contracts of the contract id,
        sorted by id,
      * `{:homes, sources}`: the applications that share code (see
        `homes/1`),
      * `{{:places, id}, ids}`: where the code `id` intercepts (see
        `places/2`),
      * `{{:saving, id}, ids}` and `{{:stands_for, id}, id}`: the functions
        that stand for one where calls save by it in one way, and back
        (see `SdmapReach.Saves.apart/2`), and `{:saving, boolean}`: whether
        there are any. The steps of chains go to these, all other rows
        only have the function itself,
      * `{{:followed, id}, links}`: the links out of a method that calls what another
        does for the constants that it gives, or that is one (see
        `SdmapReach.Given.apart/3`), and `{{:shown, id}, element}`: such a caller as
        the map has it, `e` has it with these calls,
      * `{{:intercepted, id}, links}`: the `intercepts` links to the
        element, sorted as `in`, and `{{:represented, id}, ids}`: the
        `from` of its `represents` links, in that order; only these of all
        links to an element are what `aspect_access/1` reads,
      * `{:intercepts, boolean}`: whether the map has `intercepts` links,
      * `{:containers, containers}`: what the generic types hold that the
        attributes `containers` name (see `containers/1`),
      * `{:entries, entries}`: every entry of `SdmapCore.Query.entries/5`
        as `{id, method ids, type, technology, exported}`, sorted, so that
        entries can be chosen without reading their elements, and
        `{{:exposed, id}, n}` for each that it lists by default, with its
        number among them,
      * `{:gaps, gaps}`, only in the index of the whole map: what
        `gaps/1` gives, and `{:unread, unread}` (see `unread?/1`),
      * the steps of all chains, only in the index of the whole map (see
        `SdmapCore.Query.Ways`): `{{:ways, kind}, {starts, data}}`,
        `{{:effect, n}, link}`, `{{:nodes, id}, nodes}`,
        `{{:trigger, n}, trigger}` and `{:times, times}`;
    * `ids`: all ids, sorted, for prefix lookups;
    * `search`: the lowercase keys and names of all elements in one binary,
      the offset where each element's part starts, and for each element
      `{id, key, type, lowercase key, lowercase name}`, all sorted by
      key and id, for `find`.

  In an index in files, all three are the open `SdmapCore.Query.Index.Files`;
  `cache` is then the key in the process dictionary of the rows read (see `cached/2`),
  or nil. While the rows are made, `table` is a map of them and `search` nil.
  `brief`: whether `element/2` gives the brief rows (see `brief/1`).
  """
  @type t :: %__MODULE__{
          table: :ets.tid() | Files.t() | %{term() => term()},
          ids: tuple() | Files.t(),
          search: {binary(), tuple(), tuple()} | Files.t() | nil,
          cache: reference() | nil,
          brief: boolean()
        }

  @realization SdmapSpec.Contract.realization_links()
  @entry_types ~w(operation channel trigger)

  # Separates the texts in the search binary; a term that contains it
  # matches nothing, since no key or name holds it.
  @separator <<0>>

  @doc """
  Indexes elements and links. Links to or from an element that is not
  among `elements` are left out. `extra` are more rows, as for `write/5`.
  """
  @spec new([Element.t()], [Link.t()], [{term(), term()}]) :: t()
  def new(elements, links, extra \\ []) do
    {rows, ids, search} = rows(elements, links, extra, true)
    table = :ets.new(__MODULE__, [:set, :protected, read_concurrency: true])
    :ets.insert(table, extra ++ rows)
    %__MODULE__{table: table, ids: ids, search: search}
  end

  @doc """
  Writes the index of `elements` and `links` into the folder `dir` (see
  `SdmapCore.Query.Index.Files`); `extra` are more rows, such as the
  shadows of a view (`{{:shadow, id}, id}`). For a view, `whole` has the elements
  of the whole map and a function that gives what writing its index returned.
  """
  @spec write(
          Path.t(),
          [Element.t()],
          [Link.t()],
          [{term(), term()}],
          {[Element.t()], (-> Files.written())} | nil
        ) :: {:ok, Files.written()} | {:error, File.posix()}
  def write(dir, elements, links, extra \\ [], whole \\ nil) do
    {rows, ids, search} = rows(elements, links, extra, whole == nil)
    {all, written} = whole || {elements, nil}
    Files.write(dir, extra ++ rows, ids, search, Map.new(all, &{&1.id, &1}), written)
  end

  @doc """
  Opens the index that `write/5` wrote into `dir`; `sizes` are the sizes
  its files must have, by file name. Read the index like one in memory and
  `delete/1` it when done, which closes its files. Option `memory`: see
  `SdmapCore.Query.Index.Files.open/3`; option `whole`: the open index of
  the whole map, for that of a view, which must be closed before it.
  """
  @spec open(Path.t(), %{String.t() => non_neg_integer()}, keyword()) ::
          {:ok, t()} | {:error, String.t()}
  def open(dir, sizes, opts \\ []) do
    opts = if whole = opts[:whole], do: Keyword.put(opts, :whole, whole.table), else: opts

    with {:ok, files} <- Files.open(dir, sizes, opts),
         do: {:ok, %__MODULE__{table: files, ids: files, search: files}}
  end

  @doc "The element a view shows in place of the element `id` (see `write/5`), or `id`."
  @spec shadow(t(), String.t()) :: String.t()
  def shadow(index, id), do: lookup(index, {:shadow, id}, id)

  # The rows, the sorted ids and the search of an index. The steps of all
  # chains are only in that of the whole map (`whole?`), which alone is
  # asked for them.
  defp rows(elements, links, extra, whole?) do
    elements = sorted(elements, & &1.id)
    given = Dispatched.given_apart(elements, links)
    {all, apart, saving} = Dispatched.saves_apart(given)
    # Most maps have none that stand apart: then both lists are one.
    each = if saving == %{}, do: [links], else: [links, apart]
    certain = each |> Enum.concat() |> Dispatched.certain()
    objects = each |> Enum.concat() |> Dispatched.objects()
    conditional = each |> Enum.concat() |> Dispatched.conditional()
    {each, reaches} = each |> Enum.map(&Dispatched.split/1) |> Enum.unzip()
    reaches = Enum.reduce(reaches, &Map.merge/2)
    by_id = Map.new(all, &{&1.id, &1})
    each = Enum.map(each, &known(&1, by_id))
    [known, apart] = [hd(each), List.last(each)]
    entries = entries(elements, known, by_id)
    by_key = Enum.sort_by(elements, &{&1.key, &1.id})

    rows = [
      for(e <- all, do: {{:e, e.id}, e}),
      for({own, id} <- saving, do: {{:stands_for, own}, id}),
      {:saving, saving != %{}},
      groups(:saving, Enum.group_by(Enum.sort(saving), &elem(&1, 1), &elem(&1, 0))),
      for(%Element{attributes: %{"control_flow" => %{}}} = e <- elements) do
        {{:brief, e.id}, Files.brief(e)}
      end,
      groups(:out, Enum.group_by(known, & &1.from)),
      groups(:in, Enum.group_by(known, & &1.to)),
      refs(by_key),
      chain(all, apart, by_id, conditional),
      reach_rows(reaches, certain, for({{:shadow, id}, s} <- extra, into: %{}, do: {id, s})),
      for({{from, to}, object} <- objects, do: {{:object, from, to}, object}),
      given_rows(elements, given),
      {:containers, SdmapSdk.Containers.all(elements)},
      {:homes, SdmapReach.homes(known, &by_id[&1])},
      {:entries, entries},
      for(
        {{id, _, _, _, _}, n} <-
          entries |> SdmapSpec.Contract.exposed(&elem(&1, 3)) |> Enum.with_index(),
        do: {{:exposed, id}, n}
      ),
      place_rows(known, Map.drop(by_id, Map.keys(saving))),
      aspect_rows(apart)
    ]

    rows = List.flatten(rows)
    ids = all |> Enum.map(& &1.id) |> Enum.sort() |> List.to_tuple()

    rows =
      if whole? do
        targets = Dispatched.targets(apart, reaches, certain, objects, by_id)

        rows = [
          {:gaps, gap_rows(elements, all, saving)},
          {:unread, SdmapReach.Words.unread?(elements)} | rows
        ]

        ways(rows, ids, apart, targets) ++ rows
      else
        rows
      end

    {rows, ids, search(by_key)}
  end

  # The methods whose calls lead to what another does for the constants that they give, as the
  # map has them, and the links that code follows from each such method.
  defp given_rows(_elements, {_all, _links, given}) when given == %{}, do: []

  defp given_rows(elements, {all, links, given}) do
    {links, _reaches} = Dispatched.split(links)

    followed =
      for %{type: "calls"} = l when is_map_key(given, l.to) <- links,
          into: MapSet.new(Map.keys(given)),
          do: l.from

    [
      for({e, own} when e != own <- Enum.zip(elements, all), do: {{:shown, e.id}, e}),
      links
      |> Enum.filter(&(&1.from in followed))
      |> known(Map.new(all, &{&1.id, &1}))
      |> Enum.group_by(& &1.from)
      |> then(&groups(:followed, &1))
    ]
  end

  # What a run reports about a class concerns each of its methods.
  defp gap_rows(elements, all, saving) do
    own =
      for %{attributes: %{"diagnostics" => [_ | _]}} = e <- elements,
          into: %{},
          do: {e.id, e.parent}

    if own == %{} do
      []
    else
      for {e, n} <- all |> Enum.sort_by(& &1.id) |> Enum.with_index(),
          id <- [Map.get(saving, e.id, e.id) | if(e.type == "function", do: [e.parent], else: [])],
          is_map_key(own, id),
          do: {n, id, own[id]}
    end
  end

  defp known(links, by_id) do
    links
    |> sorted(&{&1.from, &1.type, &1.to})
    |> Enum.filter(&(Map.has_key?(by_id, &1.from) and Map.has_key?(by_id, &1.to)))
  end

  defp ways(rows, ids, links, targets) do
    cache = opened_cache()
    index = %__MODULE__{table: Map.new(rows), ids: ids, search: nil, cache: cache}

    try do
      Ways.rows(index, links, targets)
    after
      Process.delete(cache)
    end
  end

  # What the dispatched calls reach, as the index shows the methods (the
  # element that shadows each).
  defp reach_rows(reaches, certain, shadows) do
    shown = fn ids -> ids |> Enum.map(&Map.get(shadows, &1, &1)) |> Enum.uniq() |> Enum.sort() end

    [
      for({{from, to}, ids} <- reaches, do: {{:reaches, from, to}, shown.(ids)}),
      for({{from, to}, ids} <- certain, do: {{:certain, from, to}, shown.(ids)})
    ]
  end

  # The list itself if it is already sorted by `key`, as a map's elements
  # and links are; sorted otherwise.
  defp sorted(list, key) do
    keys = Enum.map(list, key)
    if keys == Enum.sort(keys), do: list, else: Enum.sort_by(list, key)
  end

  defp chain(elements, known, by_id, conditional) do
    key = fn id -> by_id[id].key end
    known = Steps.waiting(known, elements, by_id)
    calls = from(known, &(&1.type == "calls"), &call_rank(&1, key))

    if_so = fn link ->
      if Surely.conditional?(conditional, link),
        do: conditional |> Surely.settled(link) |> Aspects.conditional(),
        else: link
    end

    uses =
      known
      |> from(&(role(&1) == :out), &{&1.type, key.(&1.to), &1.to})
      |> Map.new(fn {id, ls} ->
        {id, Enum.map(ls, &if(entities?(&1), do: if_so.(&1), else: &1))}
      end)

    reads = from(known, &(&1.type == "reads"), &{key.(&1.to), &1.to})

    [
      groups(:calls, calls),
      groups(:uses, uses),
      groups(:reads, reads),
      steps(elements, {calls, uses, reads}, key, step_access(known, by_id), if_so),
      groups(
        :offered,
        known |> Enum.filter(&(role(&1) == :in)) |> Enum.group_by(& &1.to)
      ),
      groups(
        :overriders,
        known
        |> Enum.filter(&(&1.type in ["overrides", "implements"]))
        |> Enum.group_by(& &1.to, & &1.from)
      ),
      groups(
        :contract,
        for(e <- elements, SdmapSpec.Contract.concept(e.type) != nil, do: e)
        |> Enum.group_by(&contract_id/1, & &1.id)
      )
    ]
  end

  # The links that `keep?` keeps, by the element they come from, sorted.
  defp from(links, keep?, rank) do
    links
    |> Enum.filter(keep?)
    |> Enum.group_by(& &1.from)
    |> Map.new(fn {from, ls} -> {from, Enum.sort_by(ls, rank)} end)
  end

  # How `SdmapCore.Query.Aspects` reads what intercepts steps of methods and
  # the interceptors that a framework provides.
  defp step_access(known, by_id) do
    intercepts =
      known
      |> Enum.filter(
        &(&1.type == "intercepts" and
            (Resolver.at_steps?(&1) or Aspect.provided?(by_id[&1.to])))
      )
      |> Enum.group_by(& &1.to)

    %{
      element: &by_id[&1],
      intercepts_to: &Map.get(intercepts, &1, []),
      represented_by: fn _id -> [] end
    }
  end

  # The rows of `steps/2`, `going_on/2` and `aspect_access/1` by method.
  defp steps(elements, {calls, uses, reads}, key, access, if_so) do
    for e <- elements,
        SdmapSpec.Contract.concept(e.type) == nil,
        [own, used, read] = Enum.map([calls, uses, reads], &Map.get(&1, e.id, [])),
        links = Enum.reject(own ++ used, &entities?/1) ++ read,
        links = links ++ for({link, _code, _} <- Aspects.apart(links, e, access), do: link),
        links != [] or Aspects.goes_on?(e),
        {links, going_on} = Aspects.in_order(links, e, key),
        round = Aspects.round_calls(e, access),
        {kind, value} <- [steps: Enum.map(links, if_so), going_on: going_on, round_calls: round],
        value not in [[], nil, %{}],
        do: {{kind, e.id}, value}
  end

  defp entities?(link), do: is_map_key(link.attributes, "entities")

  defp groups(kind, groups), do: for({id, list} <- groups, do: {{kind, id}, list})

  # Where the code of each `intercepts` link runs, as
  # `SdmapSdk.Aspect.Index.places/2` resolves it: by the id it runs from.
  defp place_rows(known, by_id) do
    intercepts = Enum.filter(known, &(&1.type == "intercepts"))

    if intercepts == [] do
      []
    else
      aspects = Resolver.new(by_id, known)

      intercepts
      |> Enum.group_by(& &1.from)
      |> Enum.map(fn {from, ls} ->
        {{:places, from},
         ls
         |> Enum.flat_map(&Resolver.places(aspects, &1))
         |> Enum.uniq()
         |> Enum.sort()}
      end)
    end
  end

  defp aspect_rows(known) do
    intercepts = Enum.filter(known, &(&1.type == "intercepts"))

    [
      {:intercepts, intercepts != []},
      groups(:intercepted, Enum.group_by(intercepts, & &1.to)),
      groups(
        :represented,
        known |> Enum.filter(&(&1.type == "represents")) |> Enum.group_by(& &1.to, & &1.from)
      )
    ]
  end

  # `elements` are sorted by key and id, and so are the ids of each group.
  defp refs(elements) do
    refs = [type_key: &(&1.type <> ":" <> &1.key), key: & &1.key, name: & &1.name]

    for {kind, value} <- refs, {named, ids} <- Enum.group_by(elements, value, & &1.id) do
      {{:ref, kind, named}, ids}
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

      {e.id, ids, e.type, get_in(e.attributes, ["contract", "technology"]),
       get_in(e.attributes, ["java", "exported"]) == true}
    end)
  end

  defp search(elements) do
    {parts, starts, infos, _offset} =
      Enum.reduce(elements, {[], [], [], 0}, fn e, {parts, starts, infos, offset} ->
        key = String.downcase(e.key)
        name = String.downcase(e.name)
        part = [key, @separator, name, @separator]
        info = {e.id, e.key, e.type, key, name}
        {[part | parts], [offset | starts], [info | infos], offset + IO.iodata_length(part)}
      end)

    {parts |> Enum.reverse() |> IO.iodata_to_binary(),
     starts |> Enum.reverse() |> List.to_tuple(), infos |> Enum.reverse() |> List.to_tuple()}
  end

  @doc "Removes the index's table. The index cannot be used afterwards."
  @spec delete(t()) :: :ok

  def delete(%__MODULE__{table: %Files{} = files}), do: Files.close(files)

  def delete(%__MODULE__{table: table}) do
    :ets.delete(table)
    :ok
  end

  @doc """
  Runs `fun` with the index and returns its result. An index in files
  then keeps each row it reads in the calling process, so that a question
  that reads the same rows again and again (such as
  `SdmapCore.Query.impact/4`) reads each only once; they are dropped
  afterwards. The rows are the same, so are the answers.
  """
  @spec cached(t(), (t() -> result)) :: result when result: term()
  def cached(%__MODULE__{table: %Files{} = files, cache: nil} = index, fun) do
    cache = opened_cache()
    files = Files.found_faster(files)

    try do
      plain(index, fun.(%{index | table: files, ids: files, cache: cache}), saving?(index))
    after
      Process.delete(cache)
    end
  end

  def cached(index, fun), do: plain(index, fun.(index), saving?(index))

  defp saving?(index), do: lookup(index, :saving, false)

  defp plain(index, found, saving?),
    do: if(saving?, do: plain(found, &stands_for(index, &1)), else: found)

  @doc """
  A result with the functions themselves (`itself` gives the id) instead of those that
  stand for one where calls save by it in one way.
  """
  @spec plain(term(), (String.t() -> String.t())) :: term()
  def plain(%Element{} = found, itself), do: %{found | id: itself.(found.id)}

  def plain(%Link{} = found, itself),
    do: %{found | from: itself.(found.from), to: itself.(found.to)}

  def plain(%{} = found, itself) when not is_struct(found),
    do: Map.new(found, fn {key, value} -> {key, plain(value, itself)} end)

  def plain(found, itself) when is_list(found), do: Enum.map(found, &plain(&1, itself))

  def plain(found, itself) when is_tuple(found),
    do: found |> Tuple.to_list() |> plain(itself) |> List.to_tuple()

  def plain(found, _itself), do: found

  @doc "The function itself, of one that stands for it where calls save by it in one way."
  @spec stands_for(t(), String.t()) :: String.t()
  def stands_for(index, id), do: lookup(index, {:stands_for, id}, id)

  @doc "The functions that stand for one where calls save by it in one way (`SdmapReach.Saves`)."
  @spec saving(t(), String.t()) :: [String.t()]
  def saving(index, id), do: lookup(index, {:saving, id}, [])

  # In the process itself: a table would copy what it holds at each reading.
  defp opened_cache do
    cache = make_ref()
    Process.put(cache, %{})
    cache
  end

  @doc """
  `fun.()`, kept under `key` while the index is `cached/2`, so that a
  question computes it once. `fun` must depend only on the index and
  `key`.
  """
  @spec memo(t(), term(), (-> value)) :: value when value: term()
  def memo(%__MODULE__{cache: nil}, _key, fun), do: fun.()

  def memo(%__MODULE__{cache: cache}, key, fun) do
    keep(cache, {:memo, key}, fun)
  end

  defp keep(cache, key, fun) do
    case Process.get(cache) do
      %{^key => value} ->
        value

      _ ->
        value = fun.()
        Process.put(cache, Map.put(Process.get(cache), key, value))
        value
    end
  end

  @doc """
  Whether the map has `intercepts` links; `true` if the index does not
  say, so that nothing is left out.
  """
  @spec intercepts?(t()) :: boolean()
  def intercepts?(index), do: lookup(index, :intercepts, true) != false

  @doc "What the generic types of the map hold (`SdmapSdk.Containers.all/1`)."
  @spec containers(t()) :: SdmapSdk.Containers.t()
  def containers(index), do: lookup(index, :containers, %{})

  @doc "The sources of the applications that share code (`SdmapReach.homes/2`)."
  @spec homes(t()) :: [String.t()]
  def homes(index), do: lookup(index, :homes, [])

  @doc """
  The elements that name a gap (attribute `diagnostics`) and concern code or
  a contract, as `{number, id, parent}`: the number of that element (see `id/2`),
  or of a method of the class with the id, and the parent of the element.
  """
  @spec gaps(t()) :: [{non_neg_integer(), String.t(), String.t() | nil}]
  def gaps(index), do: lookup(index, :gaps, [])

  @doc "Whether some of what the map describes was not read (`SdmapReach.Words.unread?/1`)."
  @spec unread?(t()) :: boolean()
  def unread?(index), do: lookup(index, :unread, false)

  @doc """
  The index with elements whose control flow is empty (`%{}`, where they
  have one). The control flows are most of a map, so a search that visits
  much of it reads and keeps only a fraction this way.
  """
  @spec brief(t()) :: t()
  def brief(index), do: %{index | brief: true}

  @doc "The element with this id, or `nil`; see `brief/1`."
  @spec element(t(), String.t()) :: Element.t() | nil
  def element(%__MODULE__{brief: true} = index, id),
    do: lookup(index, {:brief, id}, nil) || lookup(index, {:e, id}, nil)

  def element(index, id), do: lookup(index, {:e, id}, nil)

  @doc "The element as the map has it: `element/2` gives the code of a method as chains follow it."
  @spec shown(t(), String.t()) :: Element.t() | nil
  def shown(index, id), do: lookup(index, {:shown, id}, nil) || element(index, id)

  @doc """
  The links out of a method that the code follows, also of what it does for the constants of a
  call (`SdmapReach.Given`), in the order of `links/3`.
  """
  @spec followed(t(), String.t()) :: [Link.t()]
  def followed(index, id), do: lookup(index, {:followed, id}, nil) || links(index, :out, id)

  @doc "The ids of the components that represent an element."
  @spec representing(t(), String.t() | nil) :: [String.t()]
  def representing(index, id), do: lookup(index, {:represented, id}, [])

  @doc "The elements with these ids, in their order; unknown ids are left out."
  @spec elements(t(), [String.t()]) :: [Element.t()]
  def elements(index, ids) do
    for id <- ids, e = element(index, id), e != nil, do: e
  end

  defp themselves(index, ids) do
    if saving?(index), do: Enum.filter(ids, &(stands_for(index, &1) == &1)), else: ids
  end

  @doc """
  The links of a kind of row (`:out`, `:in`, `:calls`, `:uses`, `:reads`,
  `:offered`) for an element, in the row's order.
  """
  @spec links(t(), :out | :in | :calls | :uses | :reads | :offered, String.t()) :: [Link.t()]
  def links(index, kind, id), do: lookup(index, {kind, id}, [])

  @doc """
  The links along which a question goes on from the code `id`, in the
  order of its code (`SdmapReach.Flow.in_order/3`): its `calls`, its
  realization links with role `out` without those for some `entities`
  alone, its `reads`, and the code that intercepts its other steps
  (`SdmapCore.Query.Aspects.apart/3`). A link that the code follows only under a
  condition says so (`SdmapCore.Query.Aspects.conditional/1`).
  """
  @spec steps(t(), String.t()) :: [Link.t()]
  def steps(index, id), do: lookup(index, {:steps, id}, [])

  @doc """
  Where among its `steps/2` the code `id` goes on to what it intercepts
  (`SdmapCore.Query.Aspects.in_order/3`), or `nil` if it does not.
  """
  @spec going_on(t(), String.t()) :: Aspects.going_on() | nil
  def going_on(index, id), do: lookup(index, {:going_on, id}, nil)

  @doc """
  The number of an element among the entries that `SdmapCore.Query.entries/5`
  lists by default, or `nil`.
  """
  @spec exposed(t(), String.t()) :: non_neg_integer() | nil
  def exposed(index, id), do: lookup(index, {:exposed, id}, nil)

  @doc """
  The ids of the methods, contracts and classes (for callbacks) where the
  code `id` intercepts (the `from` of `intercepts` links), sorted: the places that
  `SdmapSdk.Aspect.Index.places/2` gives for its links.
  """
  @spec places(t(), String.t()) :: [String.t()]
  def places(index, id), do: lookup(index, {:places, id}, [])

  @doc "The steps of a kind of all chains (see `SdmapCore.Query.Ways`)."
  @spec ways(t(), :steps | :heights | :others | :callers | :later | :entries | :beside | :keys) ::
          {binary(), binary()} | nil
  def ways(index, kind), do: lookup(index, {:ways, kind}, nil)

  @doc "When what the steps in `ways/2` of the kind `:later` lead to runs, by the numbers there."
  @spec times(t()) :: tuple()
  def times(index), do: index |> lookup(:times, []) |> List.to_tuple()

  @doc "The link of the effect with this number (see `SdmapCore.Query.Ways`)."
  @spec effect(t(), non_neg_integer()) :: Link.t()
  def effect(index, n), do: lookup(index, {:effect, n}, nil)

  @doc "The nodes of a method that has several (see `SdmapCore.Query.Ways`), or `nil`."
  @spec nodes(t(), String.t()) ::
          {[non_neg_integer()], [non_neg_integer()], %{String.t() => non_neg_integer()}} | nil
  def nodes(index, id), do: lookup(index, {:nodes, id}, nil)

  @doc "The entry with this number among those listed by default, sorted by type, key and id."
  @spec trigger(t(), non_neg_integer()) :: Ways.trigger()
  def trigger(index, n), do: lookup(index, {:trigger, n}, nil)

  @doc "The place of an element among the sorted ids."
  @spec number(t(), String.t()) :: non_neg_integer()
  def number(index, id) do
    {count, at} = at(index)
    lower_bound(at, id, 0, count)
  end

  @doc "Whether the index has an element with this id, which is not read."
  @spec member?(t(), String.t()) :: boolean()
  def member?(index, id) do
    {count, at} = at(index)
    n = lower_bound(at, id, 0, count)
    n < count and at.(n) == id
  end

  @doc "The id at a place among the sorted ids."
  @spec id(t(), non_neg_integer()) :: String.t()
  def id(index, n), do: elem(at(index), 1).(n)

  defp at(%__MODULE__{ids: %Files{} = files}),
    do: {Files.id_count(files), &Files.id_at(files, &1)}

  defp at(%__MODULE__{ids: ids}), do: {tuple_size(ids), &elem(ids, &1)}

  @doc """
  How `SdmapSdk.Aspect.Index.resolve/2` reads the index: what intercepts a
  method or a contract, by the same rules as in memory, and what intercepts
  the calls of a method at its steps.
  """
  @spec aspect_access(t()) :: Aspects.access()
  def aspect_access(index) do
    %{
      element: &element(index, &1),
      intercepts_to: &lookup(index, {:intercepted, &1}, []),
      represented_by: &representing(index, &1),
      mapped_by: fn id -> for l <- links(index, :in, id), l.type == "maps", do: l.from end,
      round_calls: &lookup(index, {:round_calls, &1.id}, %{})
    }
  end

  @doc """
  The ids of the methods that override or implement the method `id`
  directly (`overrides` and `implements` links to it), in no particular order.
  """
  @spec overriders(t(), String.t()) :: [String.t()]
  def overriders(index, id), do: lookup(index, {:overriders, id}, [])

  @doc """
  The ids of the methods that the dispatched call of the method `to` in
  the method `from` may reach, as the index shows them (see `shadow/2`),
  sorted; nil where that is not known and every method that overrides or
  implements `to` may be reached.
  """
  @spec reaches(t(), String.t(), String.t()) :: [String.t()] | nil
  def reaches(index, from, to), do: lookup(index, {:reaches, from, to}, nil)

  @doc """
  The ids of the methods that the dispatched call of the method `to` in
  the method `from` reaches for sure, as the index shows them, sorted; nil
  where `SdmapReach.CallTargets.certain/1` has nothing.
  """
  @spec certain(t(), String.t(), String.t()) :: [String.t()] | nil
  def certain(index, from, to), do: lookup(index, {:certain, from, to}, nil)

  @doc """
  The object that the call of the method `to` in the method `from` is
  made on, as `SdmapReach.Passing.find/2` has it, or nil.
  """
  @spec object(t(), String.t(), String.t()) :: SdmapReach.Passing.at()
  def object(index, from, to), do: lookup(index, {:object, from, to}, nil)

  @doc """
  The elements a reference of a kind (`:type_key`, `:key`,
  `:name`) names, sorted by key and id.
  """
  @spec refs(t(), :type_key | :key | :name, String.t()) :: [Element.t()]
  def refs(index, kind, value), do: elements(index, lookup(index, {:ref, kind, value}, []))

  @doc "The contracts with this contract id, sorted by id."
  @spec contracts(t(), String.t()) :: [Element.t()]
  def contracts(index, contract_id),
    do: elements(index, lookup(index, {:contract, contract_id}, []))

  @doc """
  The entries (see `SdmapCore.Query.entries/5`) without their elements,
  sorted by type, key and id: id,
  method ids, type, contract technology and whether the module exports
  the package (attribute `java.exported`). `entry/2` reads one.
  """
  @spec entry_heads(t()) :: [
          %{
            id: String.t(),
            methods: [String.t()],
            type: String.t(),
            technology: String.t() | nil,
            exported: boolean()
          }
        ]
  def entry_heads(index) do
    for {id, methods, type, technology, exported} <- lookup(index, :entries, []),
        do: %{id: id, methods: methods, type: type, technology: technology, exported: exported}
  end

  @doc "The entry of a head of `entry_heads/1`, with its element and methods, or `nil`."
  @spec entry(t(), map()) :: %{element: Element.t(), methods: [Element.t()]} | nil
  def entry(index, head) do
    case element(index, head.id) do
      nil -> nil
      e -> %{element: e, methods: elements(index, head.methods)}
    end
  end

  defp lookup(%__MODULE__{table: %Files{} = files, cache: nil}, key, default),
    do: Files.lookup(files, key, default)

  defp lookup(%__MODULE__{table: %Files{} = files, cache: cache}, key, default) do
    keep(cache, key, fn -> Files.lookup(files, key, default) end)
  end

  # The rows while they are made.
  defp lookup(%__MODULE__{table: %{} = rows}, key, default), do: Map.get(rows, key, default)

  defp lookup(%__MODULE__{table: table}, key, default) do
    case :ets.lookup(table, key) do
      [{_, value}] -> value
      [] -> default
    end
  end

  @doc """
  The elements whose lowercase key or name contains `needle`
  (already lowercase), of one of `types` (all if empty), as
  `{id, key, lowercase key, lowercase name}`, sorted by key and id.
  Elements are not read, so that a term that matches much of the map stays
  cheap.
  """
  @spec candidates(t(), String.t(), [String.t()]) ::
          [{String.t(), String.t(), String.t(), String.t()}]
  def candidates(%__MODULE__{search: %Files{} = files}, needle, types) do
    {blob, starts} = Files.search(files)
    candidates(blob, starts, {Files.info_count(files), &Files.info(files, &1)}, needle, types)
  end

  def candidates(%__MODULE__{search: {blob, starts, infos}}, needle, types) do
    # A short term matches nearly everywhere; testing each element in
    # memory is cheaper than listing every match.
    if byte_size(needle) in 1..2 and not String.contains?(needle, @separator) do
      for i <- scan(infos, :binary.compile_pattern(needle)),
          found = info(elem(infos, i), types),
          found != nil,
          do: found
    else
      candidates(blob, starts, {tuple_size(infos), &elem(infos, &1)}, needle, types)
    end
  end

  defp info({id, key, type, lk, ln}, types),
    do: if(types == [] or type in types, do: {id, key, lk, ln})

  defp scan(infos, pattern) do
    for i <- 0..(tuple_size(infos) - 1)//1,
        {_, _, _, lk, ln} = elem(infos, i),
        :binary.match(lk, pattern) != :nomatch or :binary.match(ln, pattern) != :nomatch,
        do: i
  end

  defp candidates(blob, starts, {count, info}, needle, types) do
    keep? = fn {_id, _key, type, _lk, _ln} -> types == [] or type in types end

    positions =
      cond do
        String.contains?(needle, @separator) ->
          []

        needle == "" ->
          Enum.to_list(0..(count - 1)//1)

        true ->
          blob
          |> :binary.matches(needle)
          |> Enum.map(fn {pos, _} -> owner(starts, pos, 0, tuple_size(starts) - 1) end)
          |> Enum.dedup()
      end

    for i <- positions,
        {id, key, _, lk, ln} = info = info.(i),
        keep?.(info),
        do: {id, key, lk, ln}
  end

  # The index of the last start at or before pos (binary search).
  defp owner(_starts, _pos, low, high) when low >= high, do: low

  defp owner(starts, pos, low, high) do
    mid = div(low + high + 1, 2)

    if elem(starts, mid) <= pos,
      do: owner(starts, pos, mid, high),
      else: owner(starts, pos, low, mid - 1)
  end

  @doc "The elements whose id starts with `prefix`, sorted by id."
  @spec with_id_prefix(t(), String.t()) :: [Element.t()]
  def with_id_prefix(index, prefix) do
    {count, at} = at(index)
    first = lower_bound(at, prefix, 0, count)

    matching =
      first
      |> Stream.iterate(&(&1 + 1))
      |> Stream.take_while(&(&1 < count and String.starts_with?(at.(&1), prefix)))
      |> Enum.map(at)

    elements(index, themselves(index, matching))
  end

  defp lower_bound(_at, _value, low, high) when low >= high, do: low

  defp lower_bound(at, value, low, high) do
    mid = div(low + high, 2)

    if at.(mid) < value,
      do: lower_bound(at, value, mid + 1, high),
      else: lower_bound(at, value, low, mid)
  end
end
