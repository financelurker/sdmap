# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query do
  @moduledoc """
  Small, precise questions to a built map, for people and coding agents
  that should not read the whole map.

  Every function works on an `SdmapCore.Query.Index` of a map, or on its
  elements and links, which it goes through without an index
  (`SdmapCore.Query.Scan`); both give the same results. It knows no plugin. Results
  are sorted by stable keys, so the same map and arguments always give the
  same result, whatever order the elements and links come in. Lists are cut
  to a limit; the result says how many there were in total.

  An element is named by a **reference**: its id, a unique prefix of its id
  of at least 8 digits, `TYPE:KEY` (such as `class:com.example.Foo`),
  `TYPE:NAME` (such as `channel:OrderPlaced`), its key, or its name, tried
  in that order. A reference that matches several
  elements is ambiguous (a Spring bean and its class share their key, for
  example); the candidates are returned.
  """

  alias SdmapCore.Query.{
    Abstract,
    Aspects,
    Chain,
    Impact,
    Index,
    Information,
    Scan,
    Steps,
    Walk,
    Ways
  }

  alias SdmapReach, as: Reach
  alias SdmapSdk.{Element, Link}

  # Contracts through which behaviour is reached or reaches out: operations,
  # channels and triggers. Datasets are state, not entries.
  @max_candidates 20

  @typedoc "The map to ask: an index, or its elements (and links)."
  @type map_data :: Index.t() | [Element.t()]

  @typedoc "A list cut to a limit, with the number of items before the cut."
  @type page(item) :: %{items: [item], total: non_neg_integer()}

  @typedoc "Why a reference names no single element."
  @type ref_error :: {:not_found, String.t()} | {:ambiguous, String.t(), [Element.t()]}

  @typedoc """
  Why `impact/4` or `path/5` cannot start from an element: it is none of
  the types they take (see `impact/4`).
  """
  @type flow_error :: ref_error() | {:no_start, Element.t()}

  @typedoc "One step of `links/4`: how deep, which way, which link, from which element, to which one."
  @type hop :: %{
          depth: pos_integer(),
          direction: :in | :out,
          link: Link.t(),
          via: Element.t(),
          element: Element.t()
        }

  @typedoc "An element with its parents and its number of links by direction and type."
  @type detail :: %{
          element: Element.t(),
          ancestors: [Element.t()],
          links_out: %{String.t() => pos_integer()},
          links_in: %{String.t() => pos_integer()}
        }

  @doc """
  Elements whose key or name contains `term`, ignoring case. Exact matches
  come first, then those that start with the term, then the rest; within
  each, by key and id. Option `types` keeps only elements of these types.
  """
  @spec find(map_data(), String.t(), [String.t()], pos_integer()) :: page(Element.t())
  def find(elements, term, types, limit) when is_list(elements),
    do: Scan.find(elements, term, types, limit)

  def find(%Index{} = index, term, types, limit) do
    needle = String.downcase(term)

    # Candidates come sorted by key and id, so each rank keeps that order
    # and only the first `limit` of each are kept.
    {counts, firsts} =
      index
      |> Index.candidates(needle, types)
      |> Enum.reduce({{0, 0, 0}, {[], [], []}}, fn {id, _key, lk, ln}, {counts, firsts} ->
        # Every candidate contains the needle.
        rank =
          cond do
            lk == needle or ln == needle -> 0
            :binary.part(lk, 0, min(byte_size(needle), byte_size(lk))) == needle -> 1
            :binary.part(ln, 0, min(byte_size(needle), byte_size(ln))) == needle -> 1
            true -> 2
          end

        n = elem(counts, rank)
        counts = put_elem(counts, rank, n + 1)

        if n < limit,
          do: {counts, put_elem(firsts, rank, [id | elem(firsts, rank)])},
          else: {counts, firsts}
      end)

    ids =
      firsts |> Tuple.to_list() |> Enum.flat_map(&Enum.reverse/1) |> Enum.take(limit)

    %{items: Index.elements(index, ids), total: counts |> Tuple.to_list() |> Enum.sum()}
  end

  @typedoc """
  The references that `complete/3` found: the first `limit` of them, how
  many there are, and the longest prefix that all of them share.
  """
  @type completion :: %{items: [String.t()], total: non_neg_integer(), common: String.t()}

  @doc """
  The references that start with `word`, ignoring case, for completing a
  reference on the command line: the names and keys of the elements, each
  once, sorted by their bytes and cut to `limit`. `common` is the longest
  prefix that all of them share, even those cut off, so that a shell can
  complete that far. An empty word, and references with control
  characters, which a shell cannot complete, give none.
  """
  @spec complete(map_data(), String.t(), pos_integer()) :: completion()
  def complete(elements, word, limit) when is_list(elements),
    do: Scan.complete(elements, word, limit)

  def complete(%Index{}, "", _limit), do: Scan.completion([], 0)

  def complete(%Index{} = index, word, limit) do
    needle = String.downcase(word)
    candidates = Index.candidates(index, needle, [])

    keys = for {_id, key, lk, _ln} <- candidates, String.starts_with?(lk, needle), do: key

    # Names are not in the candidates; only the elements whose name
    # matches are read.
    names =
      index
      |> Index.elements(for {id, _, _, ln} <- candidates, String.starts_with?(ln, needle), do: id)
      |> Enum.map(& &1.name)

    Scan.completion(keys ++ names, limit)
  end

  @doc "Resolves a reference to one element."
  @spec resolve(map_data(), String.t()) :: {:ok, Element.t()} | {:error, ref_error()}
  def resolve(elements, ref) when is_list(elements),
    do: Scan.resolve(elements, ref)

  def resolve(%Index{} = index, ref) do
    lookups = [
      fn -> index |> Index.element(ref) |> List.wrap() end,
      fn -> if byte_size(ref) >= 8, do: Index.with_id_prefix(index, ref), else: [] end,
      fn -> Index.refs(index, :type_key, ref) end,
      fn -> typed(index, ref) end,
      fn -> Index.refs(index, :key, ref) end,
      fn -> Index.refs(index, :name, ref) end
    ]

    Enum.find_value(lookups, {:error, {:not_found, ref}}, fn lookup ->
      case lookup.() |> sort() do
        [] -> nil
        [one] -> {:ok, one}
        many -> {:error, {:ambiguous, ref, Enum.take(many, @max_candidates)}}
      end
    end)
  end

  # `TYPE:NAME`, from the names the index holds.
  defp typed(index, ref) do
    case String.split(ref, ":", parts: 2) do
      [type, name] -> index |> Index.refs(:name, name) |> Enum.filter(&(&1.type == type))
      _ -> []
    end
  end

  @doc """
  One element with its chain of parents (the outermost first) and the
  number of its outgoing and incoming links by type.
  """
  @spec show(map_data(), [Link.t()], String.t()) :: {:ok, detail()} | {:error, ref_error()}
  def show(elements, links, ref) when is_list(elements),
    do: Scan.show(elements, links, ref)

  def show(%Index{} = index, _links, ref) do
    with {:ok, element} <- resolve(index, ref) do
      {:ok,
       %{
         element: Index.shown(index, element.id),
         ancestors: ancestors(element, index, []),
         links_out: index |> Index.links(:out, element.id) |> Enum.frequencies_by(& &1.type),
         links_in: index |> Index.links(:in, element.id) |> Enum.frequencies_by(& &1.type)
       }}
    end
  end

  defp ancestors(%{parent: nil}, _index, acc), do: acc

  defp ancestors(%{parent: parent}, index, acc) do
    case Index.element(index, parent) do
      nil -> acc
      p -> ancestors(p, index, [p | acc])
    end
  end

  @doc """
  The elements reached from one element over its links, breadth first, up
  to `depth` steps: `direction` `:out` follows links from it, `:in` to it,
  `:both` either way. `types` keeps only links of these types (all if
  empty). Each element is reached once, at its smallest depth; per depth,
  hops are sorted by direction, link type, key and id.
  """
  @spec links(map_data(), [Link.t()], String.t(), keyword()) ::
          {:ok, Element.t(), page(hop())} | {:error, ref_error()}
  def links(elements, links, ref, opts) when is_list(elements),
    do: Scan.links(elements, links, ref, opts)

  def links(%Index{} = index, _links, ref, opts) do
    with {:ok, start} <- resolve(index, ref) do
      hops =
        Walk.hops(start, opts, &links_of(index, &1, &2, opts[:types]), &Index.element(index, &1))

      {:ok, start, Walk.page(hops, Keyword.get(opts, :limit, 50))}
    end
  end

  defp links_of(index, direction, id, types),
    do: for(l <- Index.links(index, direction, id), types in [nil, []] or l.type in types, do: l)

  @typedoc """
  One step of `chain/4`: how deep, the link followed (a `calls` link or a
  realization link), the element it came from and the element reached;
  `seen` if the element was already expanded earlier in the chain (it is
  then not expanded again), `ends` for a contract that ends the chain
  (stored `data` and `configuration`), `dispatch` for a method that a
  `calls` link with `dispatch: true` may reach instead of the method it
  leads to (`link` is then that `calls` link), `condition` and `repeated` when the code
  of `via` takes the step (`nil` and false if the map does not tell), `resumed` for code that
  intercepts the steps before it, where it goes on behind them, `cut` where
  the chain goes on deeper than asked for. In a view that hides code (option `shown`),
  `hidden` if only hidden code takes the step, and `through` the links on the way there that
  say when what they lead to runs.
  """
  @type step :: %{
          depth: pos_integer(),
          link: Link.t(),
          via: Element.t(),
          element: Element.t(),
          seen: boolean(),
          ends: boolean(),
          dispatch: boolean(),
          resumed: boolean(),
          cut: boolean(),
          hidden: boolean(),
          through: [Link.t()],
          condition: SdmapReach.Flow.condition(),
          repeated: boolean(),
          later: SdmapReach.Concurrent.later()
        }

  @doc """
  The chain of interactions from one element, as the specification's
  "Following a chain" describes it, depth first: from code, its `calls`,
  each followed, if the call is marked
  `dispatch: true`, by the methods that override or implement the called
  one, directly or further down (following `overrides` and `implements`
  links backwards, by key), and
  the contracts it realizes with role `out` and the stored data it reads, where the chain
  ends, all in the order of the
  code (`SdmapReach.Flow.in_order/3`; where the control flow does
  not place them, calls in their `order`, then by key, then the
  contracts by link type and key); from a contract, the code that
  realizes a contract with the same contract id, or one that a `matches`
  link joins with it, with role `in`, in this map (by link type and key),
  and from an interaction then the classes and data types it `carries`
  (by key).
  A `configuration` contract ends the chain; so does a `data` contract,
  unless a `trigger` stands for data arriving there, and then the chain
  goes on to the code that handles it (`SdmapReach`). Each element is expanded once; a later step to it is marked
  `seen`. Steps deeper than `depth` (default 8, `:all` for no bound) are left
  out, and the step they follow is marked `cut`. Option `limit` (default 50, `:all` for
  no bound): how many steps come back. Code of an
  artifact that several applications contain is followed in the
  application the chain is in (rule 9, `SdmapReach.own/3`), and expanded
  once for each.

  The option `shown` gives what a view shows of an element (`t:SdmapCore.Query.Chain.shown/0`,
  default: it itself): the chain goes on through hidden code, as
  `SdmapCore.Query.Chain` describes.

  With the option `abstract`, a function that gives the element showing an
  element in a view with abstractions (or `nil`), the chain goes from
  contract to contract instead, with conditions, as
  `SdmapCore.Query.Abstract` describes; it reads the whole map, since only
  the methods hold the control flow. There the option `label`, a function
  of a method, gives the text that names it in a step's `after` and
  `calls` (default: its name).
  """
  @spec chain(map_data(), [Link.t()], String.t(), keyword()) ::
          {:ok, Element.t(), page(step())} | {:error, ref_error()}
  def chain(elements, links, ref, opts) when is_list(elements),
    do: Scan.chain(elements, links, ref, opts)

  def chain(%Index{} = index, _links, ref, opts),
    do: Index.cached(index, &chain_in(&1, ref, opts))

  defp chain_in(index, ref, opts) do
    with {:ok, start} <- resolve(index, ref) do
      max = Keyword.get(opts, :depth, 8)
      homes = Index.homes(index)
      home = Reach.home(start, homes)

      steps =
        case Keyword.get(opts, :abstract) do
          nil ->
            brief = Index.brief(index)
            shown = Chain.shown(opts, &Index.stands_for(index, &1))

            Chain.steps(
              start,
              home,
              %{
                out: &out(&1, &2, brief),
                behind: &behind(&1, &2, &3, &4, brief),
                ends?: &Reach.ends?(&1, Steps.reach(index)),
                sure: &Steps.sure(index, &1, &2),
                shown: &Index.memo(index, {:shown, &1.id}, fn -> shown.(&1) end)
              },
              max
            )

          owner ->
            access = %{
              next: fn element, home ->
                reads = for step <- reads(element, home, index), do: [step]
                steps(element, home, index, reads)
              end,
              home: home,
              behind: &Reach.behind(&1, &2, fn id -> Index.element(index, id) end, homes),
              element: &Index.element(index, &1),
              owner: owner,
              label: Keyword.get(opts, :label, & &1.name),
              sure: &Steps.sure(index, &1, &2),
              ends?: &Reach.ends?(&1, Steps.reach(index)),
              unread: Index.unread?(index),
              number: &Index.number(index, &1),
              leads?: &Ways.leads?(index, &1, &2)
            }

            Abstract.chain(start, access, max)
        end

      page = Walk.page(steps, Keyword.get(opts, :limit, 50))
      full = {&Index.element(index, &1), &Steps.unconditional(&1, index)}
      {:ok, start, Chain.timed(page, opts, full)}
    end
  end

  @doc """
  The elements that `start` leads to, in any depth, itself included, that
  have `diagnostics`: what the map does not know there, as `impact/4` gives them. The
  data is that of the whole map, not of a view.
  """
  @spec gaps(map_data(), [Link.t()], Element.t()) :: [Element.t()]
  def gaps(elements, links, start) when is_list(elements) do
    if Enum.any?(elements, &is_map_key(&1.attributes, "diagnostics")),
      do: indexed(elements, links, &gaps(&1, [], start)),
      else: []
  end

  def gaps(%Index{} = index, _links, start) do
    Index.cached(index, fn index ->
      brief = Index.brief(index)
      start |> entered(brief) |> Impact.gaps_behind(brief)
    end)
  end

  @doc """
  The other elements with `diagnostics` that concern an element, by key and id:
  of a method its class, of a class its methods, and of what represents a class
  that class and its methods. The data is that of the whole map, not of a view.
  """
  @spec gaps_around(map_data(), [Link.t()], Element.t()) :: [Element.t()]
  def gaps_around(elements, links, element) when is_list(elements) do
    gaps = for %{attributes: %{"diagnostics" => [_ | _]}} = e <- elements, do: {e, e.id, e.parent}
    out = for l <- links, l.from == element.id, do: l
    for {e, _, _} <- around(gaps, out, element), do: e
  end

  def gaps_around(%Index{} = index, _links, element) do
    found = around(Index.gaps(index), Index.links(index, :out, element.id), element)

    Index.elements(index, for({_, id, _} <- found, uniq: true, do: id))
    |> Enum.sort_by(&{&1.key, &1.id})
  end

  defp around(gaps, out, element) do
    classes = [element.id | for(%{type: "represents", to: to} <- out, do: to)]
    above = if element.type == "function", do: element.parent

    Enum.filter(gaps, fn {_, id, parent} ->
      id != element.id and (id == above or id in classes or parent in classes)
    end)
  end

  @doc """
  Those of the `contracts` that no code of the map receives (`SdmapReach.offerers/2`), by id:
  a request or a message ends there. Each with whether that is only possible, as some of what
  the map describes was not read. The data is that of the whole map, not of a view.
  """
  @spec unserved(map_data(), [Link.t()], [Element.t()]) :: %{String.t() => boolean()}
  def unserved(_elements, _links, []), do: %{}

  def unserved(%Index{} = index, _links, contracts),
    do: Index.cached(index, &unserved_by(Steps.reach(&1), Index.unread?(&1), contracts))

  def unserved(elements, links, contracts),
    do: unserved_by(Reach.access(elements, links), Reach.Words.unread?(elements), contracts)

  defp unserved_by(access, unread?, contracts),
    do: for(c <- contracts, Reach.offerers(c, access) == [], into: %{}, do: {c.id, unread?})

  defp out(element, home, index) do
    if SdmapSpec.Contract.concept(element.type) == nil do
      # Hidden code is followed for each shown code that runs it.
      Index.memo(index, {:taken, element.id, home}, fn -> Steps.taken(element, home, index) end)
    else
      element
      |> next(home, index)
      |> Aspects.out_of(element, Steps.aspect_access(index), &Steps.scoped(&1, index))
    end
  end

  # The steps along the reads links of a method that a chain in the
  # application `home` follows, by the key of the contract.
  defp reads(method, home, index) do
    for l <- Steps.own(Index.links(index, :reads, method.id), home, index),
        table = Index.element(index, l.to),
        table != nil,
        do: {l, table, false}
  end

  # What a step leads to from an element, each with whether it is reached
  # by dispatch: for code, its calls (each followed by the methods it may be
  # dispatched to) and the contracts it uses; for a contract, the code that
  # offers it, and for an interaction then the information it carries.
  # The steps from an element with the code that intercepts them (rule 7)
  # and the callbacks of their data (rule 8), in the order of its code,
  # together with `reads`: for each read its step with what belongs to it.
  defp steps(element, home, index, reads) do
    element
    |> next(home, index)
    |> Aspects.woven(element, Steps.aspect_access(index), &Steps.scoped(&1, index), reads)
  end

  defp next(element, home, index) do
    if SdmapSpec.Contract.concept(element.type) == nil do
      links = Index.links(index, :calls, element.id) ++ Index.links(index, :uses, element.id)
      for l <- Steps.own(links, home, index), step <- Steps.served(l, index, home), do: step
    else
      Steps.offered(element, Steps.reach(index)) ++ carried(element, index)
    end
  end

  # Where a chain is at what a step leads to (`t:SdmapReach.home/0`):
  # behind a contract, the application of the code that receives it (rule
  # 9), with the calls that serve this entry.
  defp behind(element, link, target, home, index) do
    cond do
      SdmapSpec.Contract.concept(element.type) != nil ->
        Reach.behind(link, home, &Index.element(index, &1), Index.homes(index))

      SdmapSpec.Contract.concept(target.type) != nil ->
        Reach.application(home)

      true ->
        Reach.called(link, home)
    end
  end

  # The `carries` links of an interaction to the information it takes in
  # or gives out, by the key of the class or data type, then its id.
  defp carried(%Element{type: "interaction"} = element, index) do
    for l <- Index.links(index, :out, element.id),
        l.type == "carries",
        target = Index.element(index, l.to),
        target != nil do
      {l, target, false}
    end
    |> Enum.sort_by(fn {l, t, _} -> {t.key, l.to} end)
  end

  defp carried(_element, _index), do: []

  @doc """
  What an element sets off and what sets it off, as
  `SdmapCore.Query.Impact` describes: `upstream`, the entries from which it
  can be reached (`SdmapCore.Query.Impact.triggers/2`); `downstream`, the
  contracts it reads, writes, requests and sends to, directly or further
  on (`SdmapCore.Query.Impact.effects/3`), with `repeated`: where else on
  the way such an effect is made too, `same`: where all of them are made that are made at
  another place, and `gaps`: the elements on the way
  that have `diagnostics`: what the map does not know there. Both cover the whole map, without
  a depth; `cut` is `true` if a search stopped at its bound. On a list of
  elements, the query indexes them first, so both give the same result.
  `lifecycle`: what the entries do to a dataset, or what an entry runs
  after, in words (`SdmapLifecycle.Report.sections/2`). `unread`: whether some
  of what the map describes was not read, so that what the map does not show may
  be there.

  The element is a method or a contract, or stands for several (`starts`):
  a class for its methods, a component for the methods of the class it
  `represents`, a data type for the operations that carry it (`carries`
  links). Then both lists hold what any of them sets off or is set off
  by. With the option `sent`, the element is a contract that code of another map
  sends to: what receives it may run later than that.
  """
  @spec impact(map_data(), [Link.t()], String.t(), keyword()) ::
          {:ok,
           %{
             element: Element.t(),
             starts: [Element.t()],
             upstream: page(Impact.trigger()),
             downstream: [Impact.effect()],
             repeated: [Impact.repeated()],
             same: [Impact.same()],
             gaps: [Element.t()],
             information: [Information.entry()],
             lifecycle: [SdmapLifecycle.Report.section()],
             cut: boolean(),
             unread: boolean()
           }}
          | {:error, flow_error()}
  def impact(elements, links, ref, opts) when is_list(elements),
    do: indexed(elements, links, &impact(&1, [], ref, opts))

  # The searches read the same rows again and again: from files, each is
  # read once (see `SdmapCore.Query.Index.cached/2`).
  def impact(%Index{} = index, _links, ref, opts),
    do: Index.cached(index, &impact_in(&1, ref, opts))

  defp impact_in(index, ref, opts) do
    limit = Keyword.get(opts, :limit, 50)
    sent? = Keyword.get(opts, :sent, false)

    with {:ok, element} <- resolve(index, ref),
         {:ok, starts} <- starts(index, element) do
      brief = Index.brief(index)
      targets = Index.elements(brief, Enum.map(starts, & &1.id))
      up = Impact.triggers(targets, brief, limit)
      down = targets |> Enum.flat_map(&entered(&1, brief)) |> Impact.effects(brief, sent?)

      information =
        Information.of(element, %{
          incoming: &Index.links(index, :in, &1),
          element: &Index.element(index, &1)
        })

      {:ok,
       %{
         element: element,
         starts: starts,
         upstream: up,
         downstream: down.effects,
         repeated: down.repeated,
         same: down.same,
         gaps: down.gaps,
         information: information,
         lifecycle: SdmapLifecycle.Report.sections(element, report_access(brief)),
         cut: down.cut,
         unread: Index.unread?(index)
       }}
    end
  end

  defp report_access(index) do
    element = &Index.element(index, &1)

    %{
      element: element,
      incoming: &Index.links(index, :in, &1),
      bringing: &SdmapLifecycle.Report.bringing(&1, element),
      unread: Index.unread?(index)
    }
  end

  @typedoc """
  One piece of cross-cutting behaviour at a place (see `aspects/4`): the
  method or contract it runs at, the `intercepts` link that applies there
  (to the place itself or to an element the place is within) and the
  code that runs (`nil` if the map does not hold it).
  """
  @type interceptor :: %{place: Element.t(), link: Link.t(), code: Element.t() | nil}

  @doc """
  The cross-cutting behaviour of an element (see the specification's
  "Cross-cutting behaviour"), both ways:

    * `interceptors`: what intercepts it, by place: for a method or a
      contract, itself; for a class, its objects (callbacks), then its
      methods; for a component, the
      methods of the class it `represents`; for an interceptor that a framework
      provides, itself. What intercepts such interceptors among these follows
      them. Places are sorted by key and
      id, the interceptors of each from the outside in
      (`SdmapSdk.Aspect.Index.outside_in/1`), as
      `SdmapSdk.Aspect.Index.resolve/2` finds them, then what intercepts
      steps of it (`SdmapSdk.Aspect.Index.at_steps/2`);
    * `places`: where it intercepts, if it is the code that runs (the
      `from` of `intercepts` links): the methods and contracts, sorted by
      key and id.

  Both are cut to the option `limit` (default 50) and give their total.
  """
  @spec aspects(map_data(), [Link.t()], String.t(), keyword()) ::
          {:ok,
           %{element: Element.t(), interceptors: page(interceptor()), places: page(Element.t())}}
          | {:error, ref_error()}
  def aspects(elements, links, ref, opts) when is_list(elements),
    do: indexed(elements, links, &aspects(&1, [], ref, opts))

  def aspects(%Index{} = index, _links, ref, opts) do
    with {:ok, element} <- resolve(index, ref) do
      access = Index.aspect_access(index)
      limit = Keyword.get(opts, :limit, 50)

      interceptors =
        index
        |> aspect_places(element)
        |> intercepting(index, access, MapSet.new())
        |> Enum.concat()

      places = index |> Index.elements(Index.places(index, element.id)) |> sort()

      {:ok,
       %{
         element: element,
         interceptors: Walk.page(interceptors, limit),
         places: Walk.page(places, limit)
       }}
    end
  end

  # What intercepts the places, then what intercepts the interceptors of a
  # framework among that, each of these once.
  defp intercepting([], _index, _access, _seen), do: []

  defp intercepting(places, index, access, seen) do
    found =
      for place <- places,
          l <-
            placed(SdmapSdk.Aspect.Index.resolve(access, place.id), access) ++
              at_steps(access, place),
          do: %{place: place, link: l, code: Index.element(index, l.from)}

    seen = Enum.reduce(places, seen, &MapSet.put(&2, &1.id))

    provided =
      for %{code: code} <- found,
          SdmapSdk.Aspect.provided?(code),
          code.id not in seen,
          uniq: true,
          do: code

    [found | intercepting(provided, index, access, seen)]
  end

  # What intercepts steps of a method, in the order of its code.
  defp at_steps(access, place) do
    access
    |> SdmapSdk.Aspect.Index.at_steps(place.id)
    |> Enum.sort()
    |> Enum.flat_map(fn {_node, links} -> placed(links, access) end)
    |> Enum.uniq()
  end

  # The links at one place, each with how it stands to the others there.
  defp placed(links, access) do
    known = Aspects.known(links, access)
    Enum.map(links, &known[&1])
  end

  # For a class, the class itself comes first: callbacks stand for its
  # objects (`mechanism: callback`), not for its methods.
  defp aspect_places(index, element) do
    methods =
      case starts(index, element) do
        {:ok, starts} when element.type != "data_type" -> sort(starts)
        _ -> []
      end

    if element.type == "unit" or SdmapSdk.Aspect.provided?(element),
      do: [element | methods],
      else: methods
  end

  # A start with the methods that intercept it when it is called from
  # outside (rule 7): their effects are the start's too.
  defp entered(start, index) do
    start
    |> Aspects.entered(Index.aspect_access(index))
    |> Aspects.likely(fn _link, _target, _dispatch -> false end)
  end

  @doc """
  The paths from one element to another, as `SdmapCore.Query.Impact.path/5`
  describes, each with the start it begins at (`from`, see `impact/4` for
  elements that stand for several); `reverse` says, where there is none,
  whether there is one the other way, and `least`, how many links one takes
  at least if that is more than `depth`; `gaps`, the elements on the paths
  that have `diagnostics`: what the map does not know there. Option `depth` (default 8): the
  most links followed, calls included. Option `sent`: see `SdmapCore.Query.Impact.path/5`.
  """
  @spec path(map_data(), [Link.t()], String.t(), String.t(), keyword()) ::
          {:ok,
           %{
             from: Element.t(),
             to: Element.t(),
             paths: [map()],
             reverse: boolean(),
             least: pos_integer() | nil,
             gaps: [Element.t()]
           }}
          | {:error, flow_error()}
  def path(elements, links, from, to, opts) when is_list(elements),
    do: indexed(elements, links, &path(&1, [], from, to, opts))

  def path(%Index{} = index, _links, from_ref, to_ref, opts),
    do: Index.cached(index, &path_in(&1, from_ref, to_ref, opts))

  defp path_in(index, from_ref, to_ref, opts) do
    with {:ok, from} <- resolve(index, from_ref),
         {:ok, froms} <- starts(index, from),
         {:ok, to} <- resolve(index, to_ref),
         {:ok, tos} <- starts(index, to) do
      depth = Keyword.get(opts, :depth, 8)
      paths = all_paths(froms, tos, index, {depth, opts[:sent]})
      reverse = paths == [] and all_paths(tos, froms, index, {depth, nil}) != []
      least = if paths == [], do: Impact.away(froms, tos, index)
      least = if least != nil and least > depth, do: least
      found = %{from: from, to: to, paths: paths, reverse: reverse, least: least}
      {:ok, Map.put(found, :gaps, Impact.gaps_on(paths, index))}
    end
  end

  defp indexed(elements, links, fun) do
    index = Index.new(elements, links)

    try do
      fun.(index)
    after
      Index.delete(index)
    end
  end

  defp all_paths(froms, tos, index, {depth, sent}) do
    for from <- froms,
        p <- Impact.path(from, tos, index, depth, sent),
        do: Map.put(p, :from, from)
  end

  # The methods and contracts an element stands for, sorted by key and id.
  defp starts(index, element) do
    cond do
      element.type == "function" or SdmapSpec.Contract.concept(element.type) != nil ->
        {:ok, [element]}

      element.type == "unit" ->
        {:ok, methods_of(index, element)}

      element.type == "component" ->
        {:ok, represented_methods(index, element)}

      element.type == "data_type" ->
        {:ok, carriers(index, element)}

      true ->
        {:error, {:no_start, element}}
    end
  end

  defp represented_methods(index, component) do
    for(
      l <- Index.links(index, :out, component.id),
      l.type == "represents",
      class = Index.element(index, l.to),
      class != nil and class.type == "unit",
      m <- methods_of(index, class),
      do: m
    )
    |> sort()
  end

  # The operations that carry a data type (`carries` links).
  defp carriers(index, data_type) do
    for(
      l <- Index.links(index, :in, data_type.id),
      l.type == "carries",
      op = Index.element(index, l.from),
      op != nil,
      do: op
    )
    |> Enum.uniq_by(& &1.id)
    |> sort()
  end

  # The methods of a class: those whose key starts with its key and `#`,
  # found in the search rows without reading every element.
  defp methods_of(index, class) do
    prefix = class.key <> "#"

    ids =
      for {id, key, _, _} <- Index.candidates(index, String.downcase(prefix), ["function"]),
          String.starts_with?(key, prefix),
          do: id

    index |> Index.elements(ids) |> Enum.filter(&(&1.parent == class.id)) |> sort()
  end

  @doc """
  The contracts of the system that behaviour runs through: the operations
  it serves or requests (such as HTTP endpoints), the channels it listens
  on or sends to, and the triggers that start it (such as schedules), each
  with the methods that realize it (sorted by key and id).
  Entries are sorted by type, key and id. `types` keeps only these types.

  By default, only the map's **exposed** contracts are listed (see the
  technology `java` and `SdmapSpec.Contract.exposed/2`): the public API of
  code (`java` and `beam` contracts) is left out unless the map has no
  other contracts, as a library has none; the result then has
  `fallback: true`. Options:

    * `technologies`: only contracts of these technologies, `java` and
      `beam` included if named; no fallback then
    * `exported`: only `java` contracts whose package the module exports
      (attribute `exported`); other technologies are kept
    * `all`: all contracts, the public API of code included, as a view of the
      code without abstractions shows them; no fallback then
  """
  @spec entries(map_data(), [Link.t()], [String.t()], pos_integer(), keyword()) ::
          %{
            items: [%{element: Element.t(), methods: [Element.t()]}],
            total: non_neg_integer(),
            fallback: boolean()
          }
  def entries(data, links, types, limit, opts \\ []) do
    # Entries are chosen by their heads; only the page is read from an index.
    {heads, read} =
      case data do
        elements when is_list(elements) ->
          {elements |> Scan.entries(links) |> Enum.map(&head/1), & &1.entry}

        %Index{} = index ->
          {Index.entry_heads(index), &Index.entry(index, &1)}
      end

    {chosen, fallback} =
      chosen(heads, Keyword.get(opts, :technologies, []), Keyword.get(opts, :all, false))

    exported_only? = Keyword.get(opts, :exported, false)

    page =
      chosen
      |> Enum.filter(
        &((types == [] or &1.type in types) and (not exported_only? or exported?(&1)))
      )
      |> Walk.page(limit)

    page
    |> Map.put(:items, page.items |> Enum.map(read) |> Enum.reject(&is_nil/1))
    |> Map.put(:fallback, fallback)
  end

  defp head(entry) do
    %{
      type: entry.element.type,
      technology: get_in(entry.element.attributes, ["contract", "technology"]),
      exported: get_in(entry.element.attributes, ["java", "exported"]) == true,
      entry: entry
    }
  end

  # The contracts to list and whether that is the fallback to the API of
  # code.
  defp chosen(all, [], true), do: {all, false}

  defp chosen(all, [], false) do
    exposed = SdmapSpec.Contract.exposed(all, & &1.technology)
    {exposed, exposed != [] and Enum.all?(exposed, &SdmapSpec.Contract.api?(&1.technology))}
  end

  defp chosen(all, techs, _all?), do: {Enum.filter(all, &(&1.technology in techs)), false}

  defp exported?(head), do: head.technology != "java" or head.exported

  defp sort(elements), do: Enum.sort_by(elements, &{&1.key, &1.id})
end
