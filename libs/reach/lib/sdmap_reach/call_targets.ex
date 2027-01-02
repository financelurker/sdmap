# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.CallTargets do
  @moduledoc """
  What the dispatched calls of a map run, found once for every reader:
  the core finds it when it has built a map, keeps it with the map and
  hands it to its queries and to the outputs (`call_targets` of
  `SdmapSdk.Output.Input`).

  It holds no elements but their keys and ids, and what several calls
  share only once. So it is small next to the map, and stays so when it is
  written to a file or copied to another process. `index/2` gives it
  the elements back.
  """

  alias SdmapReach.{Dispatch, Given, Interceptions, Passing, Results, Returns, Skipped, Surely}
  alias SdmapSdk.{Element, Link, Parallel}

  @enforce_keys [:index, :calls, :methods, :certain, :variants, :passing]
  defstruct @enforce_keys ++ [conditional: %{}, given: Given.none()]

  # `calls` has the number of what each call reaches in `methods`.
  @opaque t :: %__MODULE__{
            index: map(),
            calls: %{{String.t(), String.t()} => non_neg_integer()},
            methods: %{non_neg_integer() => [String.t()]},
            certain: %{{String.t(), String.t()} => [String.t()]},
            variants: %{String.t() => [String.t()]},
            passing: Passing.t(),
            conditional: Surely.links(),
            given: Given.t()
          }

  @doc "What the dispatched calls of the whole map with these elements and links run."
  @spec find([Element.t()], [Link.t()]) :: t()
  def find(elements, links) do
    index = Dispatch.index_of(elements, links, Map.new(elements, &{&1.id, &1}))

    index
    |> found(elements, links)
    |> with_conditional(Surely.conditional_links(elements, links))
    |> with_given(index, links)
  end

  @doc "`targets` with what methods do for the constants of a call (`SdmapReach.Given.find/3`)."
  @spec with_given(t(), Dispatch.t(), [Link.t()]) :: t()
  def with_given(targets, index, links),
    do: %{targets | given: Given.find(index, links, Map.keys(targets.variants))}

  @doc """
  The targets, elements and links with what methods do for the constants of a call apart
  (`SdmapReach.Given.apart/3`), for a reader that follows calls, and by the id of each such
  function that of the method it stands for. The links are `SdmapReach.Surely.settled/2`.
  """
  @spec apart(t(), [Element.t()], [Link.t()]) ::
          {t(), [Element.t()], [Link.t()], %{String.t() => String.t()}}
  def apart(%__MODULE__{given: given} = targets, elements, links) do
    {elements, all, of, own} = Given.apart(given, elements, links)

    if of == %{} do
      {targets, elements, settled(all, targets), of}
    else
      itself = &Map.get(of, &1, &1)

      calls =
        for %{type: "calls"} = l <- all, itself.(l.from) != l.from or itself.(l.to) != l.to, do: l

      asked = for l <- calls, do: {{l.from, l.to}, {itself.(l.from), itself.(l.to)}}
      with_variants = &for({call, own} <- asked, found = &1[own], into: &1, do: {call, found})

      conditional =
        for l <- all,
            not is_map_key(of, l.from),
            is_map_key(of, l.to),
            do: {%{l | to: of[l.to]}, l}

      targets = %{
        targets
        | calls: with_variants.(targets.calls),
          certain: with_variants.(targets.certain),
          passing: with_variants.(targets.passing),
          conditional:
            targets.conditional
            |> Map.merge(own)
            |> Map.merge(Surely.alike(targets.conditional, conditional)),
          given: Given.none()
      }

      {targets, elements, settled(all, targets), of}
    end
  end

  defp settled(links, targets),
    do: Enum.map(links, &Surely.settled(targets.conditional, &1))

  @doc "What methods do for the constants of a call (`SdmapReach.Given`)."
  @spec given(t()) :: Given.t()
  def given(%__MODULE__{given: given}), do: given

  @doc "`targets` with the links that `SdmapReach.Surely.conditional_links/2` found."
  @spec with_conditional(t(), Surely.links()) :: t()
  def with_conditional(targets, conditional), do: %{targets | conditional: conditional}

  @doc """
  The elements and links as aspects change where callers go on
  (`SdmapReach.Returns.settle/4`) and as callers use what methods return
  (`SdmapReach.Results.settle/4`), without `throws: false` where an aspect may throw
  (`SdmapReach.Skipped.settled/3`), what their calls run, and the index of
  both (`index/2`), for the steps that follow. `by_id` has the elements.

  Where the change leaves alone what the calls run, that is found once. The
  steps that follow do not ask which links code follows only under a
  condition; `with_conditional/2` adds these. With `shared?`, elements and
  links go to other processes without a copy, and these do a part of it.
  """
  @spec settled([Element.t()], [Link.t()], %{String.t() => Element.t()}, boolean()) ::
          {[Element.t()], [Link.t()], t(), Dispatch.t()}
  def settled(elements, links, by_id, shared? \\ false) do
    throwing = Skipped.settled(elements, links, by_id)

    {elements, by_id} =
      if throwing == %{},
        do: {elements, by_id},
        else: {Enum.map(elements, &Map.get(throwing, &1.id, &1)), Map.merge(by_id, throwing)}

    index = Dispatch.index_of(elements, links, by_id, shared?)
    targets = found(index, elements, links, shared?)
    links = elements |> Results.settle(links, targets, by_id) |> Returns.after_failures(by_id)

    case Returns.settle(elements, links, targets, by_id) do
      nil ->
        {elements, links, targets, index}

      {elements, links, changed, gone} ->
        new = Map.new(changed, &{&1.id, &1})

        case Dispatch.relinked(index, new, links, gone) do
          nil ->
            index = Dispatch.index_of(elements, links, Map.merge(by_id, new), shared?)
            {elements, links, found(index, elements, links, shared?), index}

          index ->
            {elements, links, found_again(targets, index, new, links), index}
        end
    end
  end

  # What is found with an index of `Dispatch.relinked/4`: other than before for the calls of
  # the methods that are new, and by where the links lead.
  defp found_again(targets, index, new, links) do
    calls =
      for {{from, _} = call, n} <- targets.calls,
          not is_map_key(new, from),
          into: Dispatch.reached(index, Map.values(new)),
          do: {call, targets.methods[n]}

    found = of(calls, Dispatch.certain(index, links), Passing.find(index, links), %{})
    %{found | index: targets.index, variants: targets.variants}
  end

  defp found(index, elements, links, shared? \\ false) do
    variants =
      Parallel.async(
        fn ->
          Map.new(Dispatch.variants(index), fn {id, classes} ->
            {id, Enum.map(classes, & &1.id)}
          end)
        end,
        shared?
      )

    certain = Parallel.async(fn -> Dispatch.certain(index, links) end, shared?)
    reached = Dispatch.reached(index, elements)
    targets = of(reached, Parallel.await(certain), Passing.find(index, links), %{})
    %{targets | index: Dispatch.pack(index), variants: Parallel.await(variants)}
  end

  @doc """
  What `reached/1`, `certain/1` and `passing/1` gave, for `steps/4`;
  `implementations` has, by the id of a method, the ids of those that
  override or implement it, directly or further down, and `made` the
  interfaces that count as classes (`SdmapReach.Dispatch.made/2`).
  """
  @spec of(map(), map(), Passing.t(), %{String.t() => [String.t()]}, MapSet.t(String.t())) :: t()
  def of(reached, certain, passing, implementations, made \\ MapSet.new()) do
    methods = reached |> Map.values() |> Enum.uniq() |> Enum.sort() |> Enum.with_index()
    numbers = Map.new(methods)

    %__MODULE__{
      index: %{implementations: implementations, made: made},
      calls: Map.new(reached, fn {call, ids} -> {call, numbers[ids]} end),
      methods: Map.new(methods, fn {ids, n} -> {n, ids} end),
      certain: certain,
      variants: %{},
      passing: passing
    }
  end

  @doc """
  The index for `SdmapReach.Dispatch.targets/5`, with the elements of the
  map, or with those that a view shows in their place under the same ids.
  """
  @spec index(t(), [Element.t()]) :: Dispatch.t()
  def index(%__MODULE__{index: index}, elements), do: Dispatch.unpack(index, elements)

  @doc "The methods that implement each method, as `SdmapReach.Dispatch.implementations/2` has them."
  @spec implementations(t(), %{String.t() => Element.t()}) :: %{String.t() => [Element.t()]}
  def implementations(%__MODULE__{index: index}, by_id),
    do: Dispatch.implementations_in(index, by_id)

  @doc "The methods that each dispatched call reaches, as `SdmapReach.Dispatch.reached/2` has them."
  @spec reached(t()) :: %{{String.t(), String.t()} => [String.t()]}
  def reached(%__MODULE__{calls: calls, methods: methods}),
    do: Map.new(calls, fn {call, n} -> {call, methods[n]} end)

  @doc """
  The methods that each dispatched call reaches (see `reached/1`), sorted
  by key and id, where the called method is one that others override or
  implement. Calls that reach the same methods share the list.
  """
  @spec methods(t(), %{String.t() => Element.t()}) :: %{{String.t(), String.t()} => [Element.t()]}
  def methods(%__MODULE__{} = targets, by_id) do
    methods =
      Map.new(targets.methods, fn {n, ids} ->
        {n, ids |> Enum.map(&by_id[&1]) |> Enum.sort_by(&{&1.key, &1.id})}
      end)

    for {{_from, to} = call, n} <- targets.calls,
        is_map_key(targets.index.implementations, to),
        into: %{},
        do: {call, methods[n]}
  end

  @doc """
  What each method leads to, for `SdmapReach.Chains.new/4`: the ids of
  the methods that it calls, and keys that lead on:

    * `{to, number}`, to the methods to follow for a dispatched call (see
      `SdmapReach.Dispatch.followed/4`). Calls that may run the same
      methods share the key, so the steps do not grow with callers times
      implementations;
    * `{:only, id}`, for the method `id` that a call may run and that leads on to
      nothing there, as its caller has chosen it (`SdmapReach.Dispatch.chosen/2`),
      and `{:start, id}`, for the method `id` with such a call where a chain starts,
      to all that the call may run;
    * `{:outer, id, gate}`, for the method `id` where it is called so that
      the code behind this gate runs (`t:SdmapReach.Interceptions.gate/0`), to
      that code;
    * `{:at, id, to}`, to the code that intercepts the call of the method
      `to` in the method `id`, or, with nil, that runs there whatever the
      method calls.

  `places` is what intercepts the methods.
  """
  @spec steps(t(), [Link.t()], %{String.t() => Element.t()}, Interceptions.places()) ::
          %{(String.t() | tuple()) => [String.t() | tuple()]}
  def steps(%__MODULE__{} = targets, links, by_id, places) do
    ctx = %{
      targets: targets,
      by_id: by_id,
      outer: places.outer,
      within: places.within,
      implementations: implementations(targets, by_id)
    }

    behind =
      for {id, gates} <- places.outer, {gate, codes} <- gates, do: {{:outer, id, gate}, codes}

    within = for {id, %{nil => codes}} <- places.within, do: {id, {:at, id, nil}, codes}
    steps = Map.new(within, fn {id, at, _codes} -> {id, [at]} end)
    known = Map.new(behind ++ for({_id, at, codes} <- within, do: {at, codes}))

    {steps, {known, _classes}} =
      for %Link{type: "calls"} = l <- links,
          not SdmapReach.unused?(l),
          reduce: {steps, {known, %{}}} do
        {steps, keys} ->
          {own, keys} = call(l, keys, ctx)
          {Map.update(steps, l.from, own, &(own ++ &1)), keys}
      end

    starts = starts(steps, known)

    steps
    |> Map.merge(known)
    |> Map.new(fn {id, to} -> {id, Enum.uniq(to)} end)
    |> Map.merge(starts)
  end

  # Where a chain starts at a method, no caller has chosen what its calls run.
  defp starts(steps, known) do
    only =
      for {key, to} <- known,
          ids = for({:only, id} <- to, do: id),
          ids != [],
          into: %{},
          do: {key, ids}

    for {id, to} <- steps,
        only != %{},
        ids = Enum.flat_map(to, &Map.get(only, &1, [])),
        ids != [],
        into: %{},
        do: {{:start, id}, Enum.uniq(ids)}
  end

  # The steps along a call; `known` has what the keys lead to, `classes`
  # those of the methods with code round them, by the key of a dispatched call.
  defp call(%Link{attributes: %{"dispatch" => true}} = link, keys, ctx) do
    {step, {known, classes}} = dispatched(link, keys, ctx)
    {round, known} = round(link, known, ctx)
    {[step | round], {known, classes}}
  end

  defp call(link, {known, classes}, ctx) do
    {round, known} = round(link, known, ctx)
    {[link.to | outer(link, ctx)] ++ round, {known, classes}}
  end

  # The code that intercepts the call as a step of the caller.
  defp round(%Link{from: from, to: to}, known, ctx) do
    with %{^from => codes} <- ctx.within,
         %Element{key: key} <- ctx.by_id[to],
         %{^key => codes} <- codes do
      {[{:at, from, to}], Map.put(known, {:at, from, to}, codes)}
    else
      _ -> {[], known}
    end
  end

  # A call that does not pass all code round the methods has a key of its
  # own, with what decides that: the object that the call is made on, or the
  # class of the caller, where that has one of the methods.
  defp dispatched(%Link{from: from, to: to} = link, {known, classes}, ctx) do
    number = ctx.targets.calls[{from, to}]
    all = {to, number}

    {known, classes} =
      if is_map_key(known, all) do
        {known, classes}
      else
        steps = every(link, number, ctx)
        of = for {:outer, id, _gate} <- steps, into: MapSet.new(), do: class(id, ctx)
        {Map.put(known, all, steps), Map.put(classes, all, of)}
      end

    case inside(link, classes[all], ctx) do
      nil ->
        {all, {known, classes}}

      inside ->
        step = {to, number, inside}
        {step, {Map.put_new_lazy(known, step, fn -> passed(known[all], link, ctx) end), classes}}
    end
  end

  # The methods that a dispatched call may run, with all code round them.
  defp every(link, number, ctx) do
    below = fn -> ctx.implementations |> Map.get(link.to, []) |> Enum.map(& &1.id) end

    methods =
      Dispatch.followed(
        link,
        ctx.targets.methods[number],
        below,
        &counts?(ctx.targets, ctx.by_id[&1])
      )

    reached = Map.get(ctx.targets.methods, number, [])
    chosen = reached |> Enum.map(&ctx.by_id[&1]) |> Dispatch.chosen(link.to)
    round = for id <- methods, gate <- gates(id, ctx), do: {:outer, id, gate}
    (methods -- chosen) ++ Enum.map(chosen, &{:only, &1}) ++ round
  end

  @doc "Whether a method counts as one that a dispatched call may run, see `SdmapReach.Dispatch.counts?/3`."
  @spec counts?(t(), Element.t() | nil) :: boolean()
  def counts?(_targets, nil), do: false

  def counts?(%__MODULE__{index: %{made: made}}, %Element{parent: unit} = method),
    do: Dispatch.counts?(method) or MapSet.member?(made, unit)

  # What keeps a call from some of the code round methods of these classes,
  # or nil.
  defp inside(%Link{from: from, to: to}, classes, ctx) do
    if MapSet.size(classes) > 0 do
      at = ctx.targets.passing[{from, to}]
      {object, held} = if is_tuple(at), do: at, else: {at, %{}}
      by = by_proxy(object, class(from, ctx), classes)
      no = for {link, :no} <- held, do: link
      if by != nil or no != [], do: {by, Enum.sort(no)}
    end
  end

  defp by_proxy(:inside, _class, _classes), do: :inside
  defp by_proxy(nil, class, classes), do: if(MapSet.member?(classes, class), do: class)
  defp by_proxy(_object, _class, _classes), do: nil

  defp passed(steps, link, ctx) do
    Enum.filter(steps, fn
      {:outer, id, gate} -> passes?(gate, link, id, ctx)
      _id -> true
    end)
  end

  defp outer(%Link{to: to} = link, ctx),
    do: for(gate <- gates(to, ctx), passes?(gate, link, to, ctx), do: {:outer, to, gate})

  defp gates(id, ctx), do: ctx.outer |> Map.get(id, %{}) |> Map.keys() |> Enum.sort()

  defp passes?(gate, %Link{from: from, to: to}, id, ctx) do
    at = ctx.targets.passing[{from, to}]
    Interceptions.passes?(gate, at, class(from, ctx), class(id, ctx))
  end

  defp class(id, ctx), do: with(%Element{parent: class} <- ctx.by_id[id], do: class)

  @doc "The links that code follows only under a condition (`SdmapReach.Surely.conditional_links/2`)."
  @spec conditional(t()) :: Surely.links()
  def conditional(%__MODULE__{conditional: conditional}), do: conditional

  @doc "The methods that a call reaches for sure, as `SdmapReach.Dispatch.certain/2` has them."
  @spec certain(t()) :: %{{String.t(), String.t()} => [String.t()]}
  def certain(%__MODULE__{certain: certain}), do: certain

  @doc """
  The methods that a dispatched call reaches for sure: `reached` are those
  it reaches (nil if that is not known), `named` those that the entry of a
  chain names for it or nil, `certain` what `certain/1` has for it or nil.
  """
  @spec sure([String.t()] | nil, [String.t()] | nil, [String.t()] | nil) :: [String.t()]
  def sure([_] = reached, nil, nil), do: reached
  def sure(_reached, nil, certain), do: certain || []

  def sure(reached, named, certain) do
    case Enum.filter(reached || [], &(&1 in named)) do
      [_] = one -> one
      _ -> certain || []
    end
  end

  @doc """
  The classes for whose objects a method runs something else, as
  `SdmapReach.Dispatch.variants/1` has them, from the elements by id.
  """
  @spec variants(t(), %{String.t() => Element.t()}) :: %{String.t() => [Element.t()]}
  def variants(%__MODULE__{variants: variants}, by_id),
    do: Map.new(variants, fn {id, classes} -> {id, Enum.map(classes, &by_id[&1])} end)

  @doc "What is known of the call of one method in another, as `SdmapReach.Passing.lookup/2` gives it."
  @spec object(t(), %{String.t() => Element.t()}) ::
          (String.t(), String.t() -> Passing.at())
  def object(%__MODULE__{passing: passing} = targets, by_id),
    do: Passing.lookup(passing, implementations(targets, by_id))

  @doc "On which objects calls are made, as `SdmapReach.Passing.find/2` has them."
  @spec passing(t()) :: Passing.t()
  def passing(%__MODULE__{passing: passing}), do: passing
end
