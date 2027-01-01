# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Concurrent do
  @moduledoc """
  What runs beside the rest of a method, read from the attributes
  `parallel` and `waits_for` of its `control_flow`, as the specification's
  "Code that runs in parallel" says, for every reader that tells what
  happens in which order.

  Everything here is a pure function of the graph. `read/1` grows with the
  number of nodes and of the entries in `waits_for`.
  """

  alias SdmapReach.Order
  alias SdmapSdk.{Element, Link}

  @typedoc """
  The keys of the methods whose code runs in parallel (`code`), the nodes
  that wait (`waits`, each with what for), the node where the method first
  waits for what a node started (`ends`), and for a node that runs in
  parallel itself the nodes it `follows`. `repeats` are the nodes that start
  code again and again (see `repeats/3`). `waited` has the `t:waits/0` of
  the methods it calls, by their key.
  """
  @opaque t :: %{
            code: MapSet.t(String.t()),
            waited: %{String.t() => waits()},
            waits: [{non_neg_integer(), [non_neg_integer()]}],
            repeats: %{non_neg_integer() => non_neg_integer()},
            ends: %{non_neg_integer() => non_neg_integer()},
            follows: %{non_neg_integer() => [non_neg_integer()]}
          }

  @typedoc """
  A step of a method for `arrange/2`: the node it stands at (or `nil`: with
  the step before it), whether it runs beside the method, and the step.
  """
  @type step(item) :: {non_neg_integer() | nil, boolean(), item}

  @typedoc """
  What a method does, with its steps in parallel together. The branches of
  `:parallel` are the tasks, each with whether a loop starts `:several`,
  and last what the method itself does meanwhile (`:rest`), if anything.
  `:waits` and `:starts` stand where the method waits for steps and where it
  starts steps that a branch shows.
  """
  @type arranged(item) ::
          {:step, item}
          | {:waits | :starts, [item]}
          | {:parallel, [{:task | :several | :rest, [arranged(item)]}]}

  @realization SdmapSpec.Contract.realization_links()

  @none %{
    code: MapSet.new(),
    waited: %{},
    waits: [],
    repeats: %{},
    ends: %{},
    follows: %{}
  }

  @doc "What runs in parallel in a method, by its `control_flow`."
  @spec read(map() | nil) :: t()
  def read(%{"nodes" => nodes} = flow) when is_list(nodes) do
    case for {%{} = node, i} <- Enum.with_index(nodes), marked?(node), do: {node, i} do
      [] -> @none
      marked -> read(marked, flow)
    end
  end

  def read(_flow), do: @none

  defp read(marked, flow) do
    parallel = for {%{"parallel" => true}, i} <- marked, into: MapSet.new(), do: i

    {waiting, following} =
      for({%{"waits_for" => on}, i} <- marked, do: {i, on})
      |> Enum.split_with(fn {i, on} -> i in on or i not in parallel end)

    follows = Map.new(following)
    ends = Enum.reduce(waiting, %{}, fn {i, on}, ends -> closed(on, follows, ends, i) end)

    %{
      code:
        for({key, {at, :code}} <- Order.places(flow), at in parallel, into: MapSet.new(), do: key),
      waited: flow |> Order.all_places() |> waited(parallel, ends),
      waits: waiting,
      repeats: repeats(flow["edges"] || [], parallel, ends),
      ends: ends,
      follows: follows
    }
  end

  defp waited(places, parallel, ends) do
    for {key, ways} <- Enum.group_by(places, &elem(&1, 0), &way(elem(&1, 1), parallel, ends)),
        waits <- [soonest(ways)],
        waits != nil,
        into: %{},
        do: {key, waits}
  end

  defp way({at, :code}, _parallel, ends) when is_map_key(ends, at), do: true
  defp way({at, :call}, _parallel, ends) when is_map_key(ends, at), do: "started"
  defp way({at, :code}, parallel, _ends), do: if(at in parallel, do: false)
  defp way(_place, _parallel, _ends), do: nil

  @doc """
  Those of the nodes `starts` that a loop runs again before the method has
  waited for them, each with the node where that loop begins: between where
  an edge goes back to and where it comes from, as the nodes stand in the
  order of the code. `ends` has where the method waits.
  """
  @spec repeats([map()], Enumerable.t(non_neg_integer()), %{non_neg_integer() => integer()}) ::
          %{non_neg_integer() => non_neg_integer()}
  def repeats(edges, starts, ends) do
    loops = for %{"from" => from, "to" => to} <- edges, to <= from, do: {to, from}

    {_loops, _open, found} =
      starts
      |> Enum.sort()
      |> Enum.reduce({Enum.sort(loops), [], %{}}, fn i, {loops, open, found} ->
        {begun, loops} = Enum.split_while(loops, fn {to, _from} -> to <= i end)
        open = begun |> Enum.reverse(open) |> Enum.drop_while(fn {_to, from} -> from < i end)

        {loops, open, repeated(open, i, ends[i], found)}
      end)

    found
  end

  # A start `i` in the innermost loop open there, unless that waits for it.
  defp repeated([{_to, from} | _], i, at, found) when at in i..from//1, do: found
  defp repeated([{to, _from} | _], i, _at, found), do: Map.put(found, i, to)
  defp repeated([], _i, _at, found), do: found

  @doc "Whether a method starts nothing in parallel and waits for nothing."
  @spec none?(t()) :: boolean()
  def none?(concurrent), do: concurrent == @none

  @doc "Whether the method starts the code of the method with key `key` beside itself."
  @spec starts?(t(), String.t()) :: boolean()
  def starts?(concurrent, key), do: key in concurrent.code

  @doc """
  The node where the method first waits for what node `i` started, or `nil`
  if it does not.
  """
  @spec ends(t(), non_neg_integer() | :none) :: non_neg_integer() | nil
  def ends(parallel, i), do: parallel.ends[i]

  @doc """
  The nodes whose code is done before that of node `i` starts, where that
  runs in parallel: of `f.thenAccept(λ)` those that `f` stands for.
  """
  @spec follows(t(), non_neg_integer()) :: MapSet.t(non_neg_integer())
  def follows(parallel, i) do
    (parallel.follows[i] || [])
    |> closed(parallel.follows, %{}, i)
    |> Map.keys()
    |> MapSet.new()
  end

  @doc """
  Whether `code`, which intercepts a call, lets it run beside the caller: a
  framework with the concern `async`.
  """
  @spec async?(Element.t() | nil) :: boolean()
  def async?(%Element{type: "component", key: "aspect " <> _} = code),
    do: "async" in List.wrap(get_in(code.attributes, ["aspect", "concerns"]))

  def async?(_code), do: false

  @doc """
  Whether a method goes on before what the use `link` of a contract starts is
  done: a request with `synchronous: false`.
  """
  @spec goes_on?(Link.t()) :: boolean()
  def goes_on?(%Link{type: "requests", attributes: %{"synchronous" => false}}), do: true
  def goes_on?(%Link{}), do: false

  @doc """
  Whether code that takes a message, by its link, runs before the one that sends it
  goes on: a `listens` link with `synchronous: true` and without a `phase` to wait for,
  such as of an event of Spring.
  """
  @spec at_once?(Link.t()) :: boolean()
  def at_once?(%Link{type: "listens", attributes: %{"synchronous" => true} = attributes}),
    do: not is_map_key(attributes, "phase")

  def at_once?(%Link{}), do: false

  @doc """
  Whether an error of such code (`at_once?/1`) reaches the one that sends the message: not if
  the link says that it is `contained`.
  """
  @spec fails_sender?(Link.t()) :: boolean()
  def fails_sender?(%Link{attributes: %{"errors" => "contained"}}), do: false
  def fails_sender?(link), do: at_once?(link)

  @typedoc """
  Whether a method waits for what one of its steps starts beside it: false if nowhere,
  true if it does for the code of the step, `"started"` if it does for what a method that
  it calls starts and leaves to it.
  """
  @type waits :: boolean() | String.t()

  @doc """
  Of several steps to the same code, the one behind which most happens at once: a step that
  says nothing also keeps what a caller waits for, and one that is waited for does not.
  """
  @spec soonest([waits() | nil]) :: waits() | nil
  def soonest(steps), do: Enum.find(["started", nil, true, false], &(&1 in steps))

  @doc """
  The link of a step of a method with its `t:waits/0` in the attribute `waits`,
  by what runs in parallel in the method (`read/1`);
  `key` is that of the method a call names. Only the steps of a chain have the
  attribute, not the map. The link itself where nothing runs beside the method, for
  which `concurrent` may be nil.
  """
  @spec waiting(Link.t(), String.t() | nil, t() | nil) :: Link.t()
  def waiting(link, key, nil), do: waiting(link, key, @none)

  def waiting(%Link{type: "calls"} = link, key, %{waited: waited}) do
    case waited do
      %{^key => waits} -> put_waits(link, waits)
      _ -> link
    end
  end

  def waiting(link, _key, concurrent),
    do: if(goes_on?(link), do: put_waits(link, not open?(link, concurrent)), else: link)

  @doc "Those of `elements` in which something runs in parallel, by id, with what (`read/1`)."
  @spec all(Enumerable.t(Element.t())) :: %{String.t() => t()}
  def all(elements) do
    for %Element{id: id, attributes: %{"control_flow" => %{} = flow}} <- elements,
        concurrent = read(flow),
        concurrent != @none,
        into: %{},
        do: {id, concurrent}
  end

  @doc "What the link of a step says of `waiting/3`, or nil."
  @spec waits(Link.t()) :: waits() | nil
  def waits(%Link{attributes: attributes}), do: attributes["waits"]

  @doc """
  The link of a step that a framework runs beside the method that makes it
  (`async?/1`): what the method waits for there is that step.
  """
  @spec beside(Link.t()) :: Link.t()
  def beside(link), do: put_waits(link, waits(link) in [true, "started"])

  defp put_waits(link, waits), do: %{link | attributes: Map.put(link.attributes, "waits", waits)}

  @typedoc """
  When something happens, if not while what sets it off waits, in the order of the way
  there: the phases of transactions (such as `after_commit`), and
  `asynchronous` for another thread. Empty if it happens at once.
  """
  @type later :: [String.t()]

  @typedoc """
  A way through the code: when what is there happens, and whether a method on it waits for
  what those behind it start beside themselves.
  """
  @type way :: {later(), waited :: boolean()}

  @doc """
  The way behind a step with this link (or, for a step from code to code, its `t:waits/0`).

      iex> alias SdmapReach.Concurrent
      iex> Concurrent.along({["after_commit"], false}, false)
      {["after_commit", "asynchronous"], false}
      iex> {[], false} |> Concurrent.along("started") |> Concurrent.along(false)
      {[], false}
  """
  @spec along(way(), Link.t() | waits() | nil) :: way()
  def along({later, _waited}, %Link{type: "listens"} = link),
    do: {behind(later, later(link)), false}

  # What receives a contract is not among what the code starts itself.
  def along(way, %Link{type: type} = link) when is_map_key(@realization, type),
    do: {way |> along(waits(link)) |> elem(0), false}

  def along(way, %Link{} = link), do: along(way, waits(link))
  def along({later, false}, false), do: {behind(later, ["asynchronous"]), false}
  def along({later, _waited}, "started"), do: {later, true}
  def along(way, nil), do: way
  # What such code starts beside itself in turn, nobody waits for.
  def along({later, _waited}, _waits), do: {later, false}

  @doc """
  When what the link of a step leads to runs: the listener of a `listens` link after a
  phase of the sender's transaction, then `asynchronous` if it says that this is in
  another thread; without a phase `asynchronous` unless the sender waits; any other step `asynchronous` if the
  method does not wait for it (`waits/1`).
  """
  @spec later(Link.t()) :: later()
  def later(%Link{type: "listens", attributes: %{"phase" => phase} = attributes})
      when is_binary(phase),
      do: if(attributes["synchronous"] == false, do: [phase, "asynchronous"], else: [phase])

  def later(%Link{type: "listens"} = link),
    do: if(at_once?(link) and waits(link) != false, do: [], else: ["asynchronous"])

  def later(link), do: if(waits(link) == false, do: ["asynchronous"], else: [])

  @doc """
  When what runs `later` happens, behind something that itself runs `before`.

      iex> SdmapReach.Concurrent.behind(["after_commit"], ["asynchronous", "after_commit"])
      ["after_commit", "asynchronous"]
  """
  @spec behind(later(), later()) :: later()
  def behind(before, []), do: before
  def behind(before, later), do: before ++ (later -- before)

  @doc """
  Whether nothing comes back for the use `link` of a contract, given the links of the
  code that offers it: a message that nobody takes at once, or `goes_on?/1`.
  """
  @spec unanswered?(Link.t(), [Link.t()]) :: boolean()
  def unanswered?(%Link{type: "publishes"}, offers), do: not Enum.any?(offers, &at_once?/1)
  def unanswered?(%Link{} = link, _offers), do: goes_on?(link)

  @doc """
  Whether a method ends without waiting for what its use `link` starts, by
  what runs in parallel in it (`read/1`).
  """
  @spec open?(Link.t(), t()) :: boolean()
  def open?(link, %{ends: ends}) do
    goes_on?(link) and
      not Enum.any?(link.attributes["nodes"] || [], &is_map_key(ends, &1))
  end

  @doc """
  The `steps` of a method in the order of its code, with those that run in
  parallel together (`t:arranged/1`): from the first that the method starts
  beside itself to where it has waited for all of them, or to its end.
  A task that follows another one alone goes on in its branch.
  """
  @spec arrange([step(item)], t()) :: [arranged(item)] when item: term()
  def arrange(steps, concurrent) do
    if Enum.any?(steps, &elem(&1, 1)) or concurrent.waits != [],
      do: steps |> events(concurrent) |> regions(concurrent, []),
      else: for({_at, _open?, item} <- steps, do: {:step, item})
  end

  # The steps, and between them the waits for some of them.
  defp events(steps, concurrent) do
    {steps, _} =
      Enum.map_reduce(steps, 0, fn {at, open?, item}, last ->
        {{at || last, 1, if(open?, do: :task, else: :step), item}, at || last}
      end)

    items = Enum.group_by(steps, &elem(&1, 0), &elem(&1, 3))

    waits =
      for {at, on} <- concurrent.waits,
          at not in on,
          items = on |> shown(items, concurrent) |> Enum.flat_map(&items[&1]),
          items != [],
          do: {at, 0, :waits, items}

    # The sort is stable: steps at one node keep their order.
    Enum.sort_by(steps ++ waits, fn {at, first, _, _} -> {at, first} end)
  end

  # The nodes that steps stand at, for one without a step those it follows.
  defp shown(on, items, concurrent) do
    on
    |> Enum.flat_map(fn i ->
      if is_map_key(items, i),
        do: [i],
        else: concurrent.follows |> Map.get(i, []) |> shown(items, concurrent)
    end)
    |> Enum.uniq()
  end

  defp regions([], _concurrent, done), do: done |> Enum.reverse() |> joined()

  defp regions([{at, _, :task, _} | _] = events, concurrent, done) do
    {region, later} = region(events, ended(concurrent, at), concurrent, [])
    regions(later, concurrent, Enum.reverse(parallel(region, concurrent), done))
  end

  defp regions([{_at, _, kind, item} | later], concurrent, done),
    do: regions(later, concurrent, [{kind, item} | done])

  # The events up to where the method has waited for all tasks among them.
  defp region([{at, _, kind, _} = event | later], till, concurrent, region)
       when at < till or (at == till and kind == :task) do
    till = if kind == :task, do: max(till, ended(concurrent, at)), else: till
    region(later, till, concurrent, [event | region])
  end

  defp region(later, _till, _concurrent, region), do: {Enum.reverse(region), later}

  # An atom is behind every number.
  defp ended(concurrent, at), do: Map.get(concurrent.ends, at, :never)

  # One call that runs its code several times and waits is a plain step.
  defp parallel([{at, _, :task, item}], %{ends: ends}) when :erlang.map_get(at, ends) == at,
    do: [{:step, item}]

  defp parallel(region, concurrent) do
    items = for {at, _, :task, item} <- region, do: {at, item}
    items = Enum.group_by(items, &elem(&1, 0), &elem(&1, 1))
    state = {%{}, %{}, []}

    {branches, _last, rest} = Enum.reduce(region, state, &branch(&1, &2, items, concurrent))
    # What the method waits for last, it waits for behind the branches.
    {waits, rest} = Enum.split_while(rest, &match?({:waits, _}, &1))
    tasks = for {_n, {kind, steps}} <- Enum.sort(branches), do: {kind, Enum.reverse(steps)}
    rest = if rest == [], do: [], else: [{:rest, rest |> Enum.reverse() |> joined()}]
    [{:parallel, tasks ++ rest} | Enum.reverse(waits)]
  end

  # `last` has the branch that a node is the last of.
  defp branch({at, _, :task, item}, {branches, last, rest}, items, concurrent) do
    follows = concurrent.follows |> Map.get(at, []) |> shown(items, concurrent)

    case follows do
      [i] when is_map_key(last, i) ->
        n = last[i]

        branches =
          Map.update!(branches, n, fn {kind, steps} -> {kind, [{:step, item} | steps]} end)

        {branches, last |> Map.delete(i) |> Map.put(at, n), rest}

      _ ->
        n = map_size(branches)
        kind = if is_map_key(concurrent.repeats, at), do: :several, else: :task
        before = Enum.flat_map(follows, &items[&1])
        steps = [{:step, item} | if(before == [], do: [], else: [{:waits, before}])]
        rest = if rest == [] or before != [], do: rest, else: [{:starts, [item]} | rest]
        {Map.put(branches, n, {kind, steps}), Map.put(last, at, n), rest}
    end
  end

  defp branch({_at, _, kind, item}, {branches, last, rest}, _items, _concurrent),
    do: {branches, last, [{kind, item} | rest]}

  # Waits, or starts, one behind the other are one.
  defp joined([{kind, a}, {kind, b} | rest]) when kind in [:waits, :starts],
    do: joined([{kind, a ++ b} | rest])

  defp joined([step | rest]), do: [step | joined(rest)]
  defp joined([]), do: []

  defp marked?(node), do: is_map_key(node, "parallel") or is_map_key(node, "waits_for")

  # `ends` with the node `at` for all of `on`, and for what they follow.
  # What has an end is not visited again.
  defp closed([], _follows, ends, _at), do: ends

  defp closed([i | on], follows, ends, at) when is_map_key(ends, i),
    do: closed(on, follows, ends, at)

  defp closed([i | on], follows, ends, at),
    do: closed(Map.get(follows, i, []) ++ on, follows, Map.put(ends, i, at), at)
end
