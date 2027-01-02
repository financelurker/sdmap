# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Aspects do
  @moduledoc """
  Cross-cutting behaviour on the way of a chain, as rule 7 of the
  specification's "Following a chain" says: where a chain reaches a method
  or leaves code through a contract, the code that intercepts that place
  runs there, from the outside in, `before` and `around` code before the
  place and the other code after it, and is followed like any other code.

  What intercepts a place comes from `SdmapSdk.Aspect.Index.resolve/2`, read
  through an `t:SdmapSdk.Aspect.Index.access/0`, so that every reader
  (`SdmapCore.Query.Index`, `SdmapCore.Query.Scan`) applies the same rules:
  links to the place or to an element it is within, their `scope`, and
  that a call within one class does not pass a proxy
  (`SdmapSdk.Aspect.Index.passes?/3`).

  Code that intercepts a single step of a method
  (`SdmapSdk.Aspect.Index.at_steps/2`) runs round the call there like code
  that intercepts the called method, outside of it. Where a chain follows
  no call at that step, such as a field or a method outside the map, it
  is a step of its own (`apart/3`).

  Code that intercepts a place is intercepted itself
  (`SdmapReach.Interceptions.nested/2`): what runs round it stands round its
  step, and its link says so in `round`, an attribute that only the steps
  of a chain have, not the map: `[id, behind]`, the id of that code and
  whether that runs behind the place.
  """

  alias SdmapReach.{Concurrent, Flow, Interceptions}
  alias SdmapSdk.Aspect
  alias SdmapSdk.Aspect.Index, as: Resolver
  alias SdmapSdk.{Element, Link}

  @typedoc "A step of a chain: the link followed, the element reached, whether by dispatch."
  @type step :: {Link.t(), Element.t(), boolean()}

  @typedoc """
  A step with what runs where the code it leads to goes on to what it
  intercepts: `inner`, or `:proceed` where a method that code calls does
  so for it (see `out/3`).
  """
  @type tree :: {Link.t(), Element.t(), boolean(), [tree()] | :proceed}

  @typedoc """
  What a method does (see `out/3`): for each of its links the steps, and
  `:proceed` where it goes on to what it intercepts.
  """
  @type out :: [{Link.t(), [tree()]} | :proceed]

  @typedoc """
  How the index is read (`t:SdmapSdk.Aspect.Index.access/0`), with an
  optional `resolve` that stands for `SdmapSdk.Aspect.Index.resolve/2`,
  such as one that keeps what it resolved, `object`, which gives the
  object that a method calls another on (`SdmapReach.Passing.find/2`),
  `round_calls`, which stands for `round_calls/2`, and `none?`, whether
  nothing in the map intercepts a place.
  """
  @type access :: %{
          required(:element) => (String.t() -> Element.t() | nil),
          required(:intercepts_to) => (String.t() -> [Link.t()]),
          required(:represented_by) => (String.t() -> [String.t()]),
          optional(:mapped_by) => (String.t() -> [String.t()]),
          optional(:resolve) => (String.t() -> [Link.t()]),
          optional(:object) => (String.t(), String.t() -> SdmapReach.Passing.at()),
          optional(:round_calls) => (Element.t() -> %{String.t() => [Link.t()]}),
          optional(:none?) => boolean()
        }

  @doc """
  The `steps` from `from` as a chain follows them: without those that
  are scoped to entities (`unscoped/1`), each with the code that
  intercepts it (`around/3`) and the callbacks of its data
  (`lifecycle/3`, with `scoped`), in the order of the code of `from`
  (`SdmapReach.Flow.in_order/3`). `reads` are sorted in with them:
  for each read of stored data, its step with what belongs to it.
  """
  @spec woven([step()], Element.t(), access(), (String.t() -> [step()]), [[step()]]) :: [step()]
  def woven(steps, from, access, scoped, reads \\ []) do
    keys = keys(steps)
    access = with_round_calls(access, from)

    own =
      for step <- unscoped(steps) ++ apart(Enum.map(steps, &elem(&1, 0)), from, access),
          do: {elem(step, 0), [step] |> around(from, access) |> lifecycle(access, scoped)}

    (own ++ for([step | _] = read <- reads, do: {elem(step, 0), read}))
    |> Flow.in_order(from.attributes["control_flow"], &key(&1, keys, access))
    |> Enum.flat_map(&elem(&1, 1))
  end

  defp keys(steps),
    do: for({_link, %Element{id: id, key: key}, _dispatch} <- steps, into: %{}, do: {id, key})

  @doc """
  What intercepts the calls of a method, by the key of the method they call
  (`SdmapReach.Order.round_calls/2`).
  """
  @spec round_calls(Element.t(), access()) :: %{String.t() => [Link.t()]}
  def round_calls(%Element{type: "function", id: id, attributes: a}, access),
    do: SdmapReach.Order.round_calls(a["control_flow"], Resolver.at_steps(access, id))

  def round_calls(_element, _access), do: %{}

  # Reads them once for all steps of `from`.
  defp with_round_calls(access, from) do
    round = round_calls(from, access)
    Map.put(access, :round_calls, fn _from -> round end)
  end

  @doc """
  The code that intercepts steps of `from` at which none of its `links`
  leads on, as steps of their own. Their links have in `at` the number of
  the node, which only the steps of a chain have, not the map. An interceptor
  that a framework provides (`SdmapSdk.Aspect.provided?/1`) has no code and no
  nodes: all code that intercepts it runs in it, with `[]` as `at`.
  """
  @spec apart([Link.t()], Element.t(), access()) :: [step()]
  def apart(links, %Element{type: "function", id: id, attributes: a}, access) do
    case Resolver.at_steps(access, id) do
      none when none == %{} ->
        []

      at_steps ->
        followed =
          for %Link{type: "calls", to: to} <- links,
              %Element{key: key} <- [access.element.(to)],
              into: MapSet.new(),
              do: key

        for {node, links} <- SdmapReach.Order.apart(a["control_flow"], at_steps, followed),
            {ran, _place} = ran(links, access),
            {_, link, _runs} <- ran,
            code = access.element.(link.from),
            code != nil,
            do: {%{link | attributes: Map.put(link.attributes, "at", node)}, code, false}
    end
  end

  def apart(_links, element, access) do
    if Aspect.provided?(element) do
      {ran, _place} = access |> resolve(element.id) |> ran(access)

      for {_, link, _runs} <- ran, code = access.element.(link.from), code != nil do
        {%{link | attributes: Map.put(link.attributes, "at", [])}, code, false}
      end
    else
      []
    end
  end

  @doc """
  The steps from `from`, each with the code that intercepts the place it
  reaches, `before` and `around` code in front of the step and the other
  code (`after`, `after_returning`, `after_throwing`) behind it: for a
  method, the links to it (and, where the step
  comes from a contract, those to the contract it offers with
  `side: "in"`); for a contract that code uses, those to the clients the
  call goes through (`clients`), then those to the contract with
  `side: "out"` (`SdmapSdk.Aspect.Index.outgoing/2`). Each is a step along its `intercepts` link to the
  code that runs (a method, or an interceptor's component), not by
  dispatch. `runs/1` tells whether a step surely runs.
  """
  @spec around([step()], Element.t(), access()) :: [step()]
  def around(steps, from, access) do
    Enum.flat_map(steps, fn {link, target, _} = step ->
      case interceptors(link, target, from, access) do
        [] -> [step]
        links -> step |> framed(links, access) |> enclosed() |> beside(link) |> flat()
      end
    end)
  end

  defp flat(trees),
    do: Enum.flat_map(trees, fn {l, t, d, inner} -> [{l, t, d} | flat(inner)] end)

  # The code in front of a step, the step, and the code behind it: each code
  # as a step with what intercepts it (`t:framed/0`).
  @typep framed :: {[framed()], step(), [framed()]}

  @spec framed(step(), [Link.t()], access()) :: framed()
  defp framed({link, target, dispatch}, links, access) do
    nested = for l <- links, do: Interceptions.nested(l, access)
    {first, place, later} = framed(nested, access, nil, :always)
    {first, {marked(link, place), target, dispatch}, later}
  end

  # For what runs round code, `round` has the id of that code and whether it
  # is behind the place, and `outer` whether it runs.
  defp framed([], _access, _round, _outer), do: {[], :always, []}

  defp framed(nested, access, round, outer) do
    of = Map.new(nested)
    {ran, place} = nested |> Enum.map(&elem(&1, 0)) |> ran(access)

    steps =
      for {link, known, runs} <- ran,
          code = access.element.(link.from),
          code != nil do
        runs = if outer == :always or runs == :never, do: runs, else: outer
        behind? = if round, do: elem(round, 1), else: not before?(link)
        {first, own, later} = framed(of[link], access, {code.id, behind?}, runs)
        runs = if own == :always or runs == :never, do: runs, else: own
        {before?(link), {first, {round(marked(known, runs), round), code, false}, later}}
      end

    {for({true, step} <- steps, do: step), place, for({false, step} <- steps, do: step)}
  end

  # The links at one place from the outside in, each as it is in the map,
  # then with whether it runs and how it stands to the others (`among/1`), and
  # whether it runs, then whether the place does.
  defp ran(links, access) do
    {runs, place} = Resolver.runs(links)
    known = known(for({link, runs} <- runs, runs != :never, do: link), access)

    {for({link, runs} <- runs, do: {link, marked(known[link] || link, runs), runs}), place}
  end

  @doc """
  The `links` that intercept one place, each as a step along it, which says
  how it stands to the others where nothing tells their order
  (`SdmapSdk.Aspect.Index.among/2`, `among/1`).
  """
  @spec known([Link.t()], access()) :: %{Link.t() => Link.t()}
  def known(links, _access) when links == [] or tl(links) == [], do: Map.new(links, &{&1, &1})

  def known(links, access) do
    among =
      Resolver.among(links, fn id ->
        case access.element.(id) do
          %Element{type: "function", parent: class} -> class
          _ -> nil
        end
      end)

    Map.new(links, fn link ->
      case among[link] do
        {relation, n} -> {link, put(link, "among", %{Atom.to_string(relation) => n})}
        nil -> {link, link}
      end
    end)
  end

  @doc """
  How a step along `link` stands to others at the same place, as `around/3`
  found it, where nothing tells their order: `%{"unordered" => 2}` or
  `%{"one_of" => 3}`, else `nil`.
  """
  @spec among(Link.t()) :: %{String.t() => pos_integer()} | nil
  def among(%Link{attributes: a}), do: a["among"]

  @doc "What a text says of `among/1`, such as `one of 3`."
  @spec among_text(%{String.t() => pos_integer()}) :: String.t()
  def among_text(%{"one_of" => n}), do: Resolver.among_text({:one_of, n})
  def among_text(%{"unordered" => n}), do: Resolver.among_text({:unordered, n})

  defp put(link, key, value), do: %{link | attributes: Map.put(link.attributes, key, value)}

  defp round(link, nil), do: link

  defp round(link, {id, behind?}),
    do: put(link, "round", [id, behind?])

  @doc """
  The steps along one link from `from`, as `woven/5` puts them, but where
  code that intercepts a step goes on to it (`goes_on?/1`), the step is
  inside that of the code (`t:tree/0`), not behind it.
  """
  @spec nested([step()], Element.t(), access(), (String.t() -> [step()])) :: [tree()]
  def nested(steps, from, access, scoped) do
    Enum.flat_map(steps, fn {link, target, _} = step ->
      wrapped(step, interceptors(link, target, from, access), access, scoped)
    end)
  end

  @doc """
  The ids of the code that surely runs whichever of `steps`, the ways that
  one link from `from` may lead, is taken: what surely intercepts them all.
  """
  @spec everywhere([step()], Element.t(), access()) :: MapSet.t(String.t())
  def everywhere(steps, from, access) do
    steps
    |> Enum.map(fn {link, target, _} = step ->
      links = if target, do: interceptors(link, target, from, access), else: []
      {first, _step, later} = framed(step, links, access)

      for {l, _, _} <- (first ++ later) |> Enum.flat_map(&enclosed/1) |> flat(),
          runs(l) == :always,
          into: MapSet.new(),
          do: l.from
    end)
    |> Enum.reduce(&MapSet.intersection/2)
  end

  @doc """
  The method `target` as a step of its own, with the code that intercepts
  it when it is called from outside, as in `nested/4`. Where such a call
  never gets to it, it is possible: one from within its class may.
  """
  @spec entered(Element.t(), access()) :: [tree()]
  def entered(target, access) do
    link = %Link{type: "calls", from: target.id, to: target.id}

    links =
      if target.type == "function",
        do: access |> resolve(target.id) |> SdmapReach.Passing.through(nil, nil, target.parent),
        else: []

    {first, {link, _, _}, later} = framed({link, target, false}, links, access)
    link = if runs(link) == :never, do: marked(link, :possible), else: link
    enclosed({first, {link, target, false}, later})
  end

  defp wrapped(step, links, access, scoped) do
    {first, place, later} = framed(step, links, access)
    place = for {l, t, d} <- lifecycle([place], access, scoped), do: {l, t, d, []}
    place |> enclosed(first, later) |> beside(elem(step, 0))
  end

  # The steps at the place of `link`: where the method does not wait for what it starts
  # there, all of them run beside it, and else what stands behind or in the code by
  # which a framework runs the rest so.
  defp beside(steps, %Link{attributes: %{"waits" => false}}), do: beside(steps)

  defp beside([{_, code, _, inner} = step | rest], link) do
    if Concurrent.async?(code),
      do: [put_elem(step, 3, beside(inner)) | beside(rest)],
      else: [put_elem(step, 3, beside(inner, link)) | beside(rest, link)]
  end

  defp beside([], _link), do: []

  defp beside(steps) do
    for {l, code, dispatch, inner} <- steps,
        do: {Concurrent.beside(l), code, dispatch, beside(inner)}
  end

  # Code and what intercepts it, with `inside` where the code goes on.
  defp enclosed({first, {link, code, dispatch}, later}, inside \\ []),
    do: enclosed([{link, code, dispatch, inside}], first, later)

  # A place inside the code in front of it that goes on to it.
  defp enclosed(place, first, later) do
    inside =
      List.foldr(first, place, fn {_, {_, code, _}, _} = step, inner ->
        if goes_on?(code), do: enclosed(step, inner), else: enclosed(step) ++ inner
      end)

    inside ++ Enum.flat_map(later, &enclosed/1)
  end

  @doc """
  The `steps` that may run (`runs/1`): each with whether it is only
  possible, by itself (`possible?` of its link, its element and what the
  step says so far; `nil` leaves it out) or as its link says. What is
  inside a step left out stays.
  """
  @spec likely([tree()], (Link.t(), Element.t(), boolean() -> boolean() | nil)) :: [tree()]
  def likely(steps, possible?) do
    Enum.flat_map(steps, fn {link, target, dispatch, inner} ->
      inner = likely(inner, possible?)

      case {runs(link), possible?.(link, target, dispatch)} do
        {runs, possible} when runs == :never or possible == nil -> inner
        {runs, possible} -> [{link, target, possible or runs == :possible, inner}]
      end
    end)
  end

  @doc "Whether the map knows where a method goes on to what it intercepts."
  @spec goes_on?(Element.t()) :: boolean()
  def goes_on?(%Element{attributes: %{"steps" => steps}}) when is_list(steps),
    do: Enum.any?(steps, &match?(%{"kind" => "proceed", "nodes" => [_ | _]}, &1))

  def goes_on?(_element), do: false

  @typedoc """
  Where a method goes on to what it intercepts: how many of its links it
  follows before, and whether the last of them is the call of a method
  that does so for it.
  """
  @type going_on :: {non_neg_integer(), boolean()}

  @doc """
  The links out of `from` in the order of its code
  (`SdmapReach.Flow.in_order/3`, with `key`), and where among them it
  goes on to what it intercepts, or `nil` if it does not.
  """
  @spec in_order([Link.t()], Element.t(), (String.t() -> String.t() | nil)) ::
          {[Link.t()], going_on() | nil}
  def in_order(links, %Element{attributes: attributes}, key) do
    flow = attributes["control_flow"]
    at = SdmapReach.Order.proceeds(attributes)
    steps = Enum.map(links, &{&1}) ++ if(at, do: [{{:node, at}}], else: [])

    case steps |> Flow.in_order(flow, key) |> Enum.split_while(&match?({%Link{}}, &1)) do
      {before, [_going_on | behind]} ->
        before = Enum.map(before, &elem(&1, 0))
        going_on = {length(before), helped?(List.last(before), flow, at, key)}
        {before ++ Enum.map(behind, &elem(&1, 0)), going_on}

      {all, []} ->
        {Enum.map(all, &elem(&1, 0)), nil}
    end
  end

  defp helped?(%Link{type: "calls", to: to}, flow, at, key),
    do: at in SdmapReach.Order.calls_to(flow, key.(to))

  defp helped?(_link, _flow, _at, _key), do: false

  @doc """
  What a method does along `links`, in this order: `steps` gives those of
  some links, `going_on` is what `in_order/3` found. Where a method
  it calls goes on for it, `:proceed` is in the step to that method.
  """
  @spec out([Link.t()], going_on() | nil, ([Link.t()] -> [{Link.t(), [tree()]}])) :: out()
  def out(links, nil, steps), do: steps.(links)

  def out(links, {n, helped?}, steps) do
    {before, behind} = Enum.split(links, n)
    before = steps.(before)

    with true <- helped?,
         {{link, [{l, method, possible, []}]}, rest} <- List.pop_at(before, -1),
         true <- goes_on?(method) do
      rest ++ [{link, [{l, method, possible, :proceed}]} | steps.(behind)]
    else
      _ -> before ++ [:proceed | steps.(behind)]
    end
  end

  @doc """
  What `from` does, as `out/3`, with the `steps` that a chain follows from
  it, in the order of its code: like `woven/5`, but with what an
  interceptor goes on to inside its step.
  """
  @spec out_of([step()], Element.t(), access(), (String.t() -> [step()])) :: out()
  def out_of(steps, from, access, scoped) do
    keys = keys(steps)
    access = with_round_calls(access, from)
    steps = unscoped(steps) ++ apart(Enum.map(steps, &elem(&1, 0)), from, access)
    by_link = Enum.group_by(steps, &elem(&1, 0))

    {links, going_on} =
      steps |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> in_order(from, &key(&1, keys, access))

    out(links, going_on, fn links ->
      for l <- links, do: {l, nested(by_link[l], from, access, scoped)}
    end)
  end

  # The steps carry most of the elements they lead to, so that their
  # keys need no reading.
  defp key(id, keys, access) do
    with nil <- keys[id], %Element{key: key} <- access.element.(id), do: key
  end

  # The link of a step that may not run says so in the attribute `runs`,
  # which only the steps of a chain have, not the map.
  defp marked(link, :always), do: link

  defp marked(link, runs),
    do: put(link, "runs", Atom.to_string(runs))

  @doc """
  The link of a step that the code goes only under a condition: it says so in `runs`,
  if it does not say that the step may not run.
  """
  @spec conditional(Link.t()) :: Link.t()
  def conditional(link), do: put(link, "runs", link.attributes["runs"] || "conditional")

  @doc "Whether the link of a step is one of `conditional/1`."
  @spec conditional?(Link.t()) :: boolean()
  def conditional?(link), do: link.attributes["runs"] == "conditional"

  @doc "Whether a step along `link` runs, as `around/3` found it (`SdmapReach.runs/1`)."
  @spec runs(Link.t()) :: Resolver.runs()
  defdelegate runs(link), to: SdmapReach

  @doc """
  The steps out of a method, as `woven/5` gives them, by place:
  `{before, step, later}` with the code in front of each step that
  intercepts it (`before` and `around`) and that behind it.
  """
  @spec by_place([step()]) :: [{[step()], step(), [step()]}]
  def by_place(steps) do
    {places, _before} =
      Enum.reduce(steps, {[], []}, fn {link, _target, _dispatch} = step, {places, before} ->
        case {link.type == "intercepts" and not is_map_key(link.attributes, "at"), places} do
          {false, _} ->
            {[{Enum.reverse(before), step, []} | places], []}

          {true, [{first, place, later} | rest]} when before == [] ->
            behind(step, {first, place, later}, rest)

          _ ->
            {places, [step | before]}
        end
      end)

    for {before, step, later} <- Enum.reverse(places), do: {before, step, Enum.reverse(later)}
  end

  defp behind({link, _, _} = step, {first, place, later}, rest) do
    if before?(link),
      do: {[{first, place, later} | rest], [step]},
      else: {[{first, place, [step | later]} | rest], []}
  end

  # What runs round code is where that code is.
  defp before?(%Link{attributes: %{"round" => [_code, behind?]}}), do: not behind?
  defp before?(%Link{attributes: a}), do: (a["phase"] || "around") in ["before", "around"]

  @doc "The steps without those that never run (`runs/1`)."
  @spec running([step()]) :: [step()]
  def running(steps), do: Enum.reject(steps, fn {link, _, _} -> runs(link) == :never end)

  @doc """
  The `intercepts` links that run where a step along `link` from `from`
  reaches `target`, from the outside in.
  """
  @spec interceptors(Link.t(), Element.t(), Element.t(), access()) :: [Link.t()]
  def interceptors(%Link{type: "intercepts"} = link, _target, _from, access),
    do: for({l, _} <- link |> Interceptions.nested(access) |> elem(1), do: l)

  def interceptors(link, %Element{type: "function"} = target, from, access) do
    offered =
      if contract?(from),
        do: access |> resolve(link.to) |> side("in"),
        else: []

    caller = if from.type == "function", do: from.parent

    own =
      access
      |> resolve(target.id)
      |> SdmapReach.Passing.through(object(access, link), caller, target.parent)

    Resolver.outside_in(at_call(link, from, access) ++ offered ++ own)
  end

  def interceptors(link, %Element{} = target, from, access) do
    if contract?(target) and not contract?(from),
      do: Resolver.outgoing(access, %{link | to: target.id}),
      else: []
  end

  # What intercepts the step at which `from` makes a call.
  defp at_call(%Link{type: "calls", to: to}, from, access) do
    round =
      case access do
        %{round_calls: round_calls} -> round_calls.(from)
        _ -> round_calls(from, access)
      end

    with true <- round != %{}, %Element{key: key} <- access.element.(to) do
      Map.get(round, key, [])
    else
      _ -> []
    end
  end

  defp at_call(_link, _from, _access), do: []

  defp object(%{object: object}, %Link{type: "calls"} = link), do: object.(link.from, link.to)
  defp object(_access, %Link{type: "calls"}), do: nil
  defp object(_access, link), do: SdmapReach.Passing.entered(link.attributes["beans"])

  # `SdmapSdk.Aspect.Index.resolve/2`, or the access's own `resolve` if it
  # brings one (one that keeps what it resolved).
  defp resolve(%{resolve: resolve}, id), do: resolve.(id)
  defp resolve(access, id), do: Resolver.resolve(access, id)

  @doc """
  The steps with the callbacks that run where a step reads or writes data
  with a `lifecycle` (rule 8): those before the access in front of its
  step, the others after it, each a step along its `intercepts` link to
  the code that runs, as likely as the access itself. After each comes
  what the code accesses for those entities alone (`scoped`, its steps
  along `reads` and `writes` links with `entities`) where they include an
  entity of the access.
  """
  @spec lifecycle([step()], access(), (String.t() -> [step()])) :: [step()]
  def lifecycle(steps, access, scoped \\ fn _ -> [] end) do
    Enum.flat_map(steps, fn {link, _target, possible} = step ->
      {before, later} = Resolver.lifecycle(access, link)
      known = known(before ++ later, access)
      entities = entities(link)

      run =
        &(&1
          |> Enum.map(fn l -> known[l] end)
          |> code(access, possible, scoped, entities)
          |> as_likely(runs(link)))

      run.(before) ++ [step] ++ run.(later)
    end)
  end

  defp as_likely(steps, :always), do: steps

  defp as_likely(steps, _runs) do
    for {l, code, possible} <- steps,
        do: {if(runs(l) == :always, do: marked(l, :possible), else: l), code, possible}
  end

  defp code(links, access, possible, scoped, entities) do
    for l <- links,
        code = access.element.(l.from),
        code != nil,
        step <-
          round_callback({l, code, possible}, access) ++
            for_entities(scoped.(code.id), entities, possible),
        do: step
  end

  # A callback with what intercepts it, as likely as the callback.
  defp round_callback({link, code, possible} = step, access) do
    case Interceptions.nested(link, access) do
      {_link, []} ->
        [step]

      {_link, nested} ->
        {first, place, later} = framed(nested, access, {code.id, not before?(link)}, :always)

        for {l, c, _} <- flat(enclosed({first, {marked(link, place), code, possible}, later})),
            do: {l, c, possible}
    end
  end

  defp for_entities(steps, entities, possible) do
    for {l, target, _} <- steps,
        target != nil,
        Enum.any?(l.attributes["entities"] || [], &(&1 in entities)),
        do: {l, target, possible}
  end

  defp entities(%Link{attributes: %{"lifecycle" => list}}) when is_list(list),
    do: for(%{"entity" => e} <- list, do: e)

  defp entities(_link), do: []

  @doc """
  The steps without those along `reads` and `writes` links with
  `entities`: code that accesses data for some entities alone does so
  only where it runs as their callback (rule 8, `lifecycle/3`).
  """
  @spec unscoped([step()]) :: [step()]
  def unscoped(steps), do: Enum.reject(steps, &scoped?/1)

  @doc "Whether a step is along a link with `entities`."
  @spec scoped?(step()) :: boolean()
  def scoped?({%Link{attributes: a}, _target, _possible}), do: Map.has_key?(a, "entities")

  defp side(links, side), do: Enum.filter(links, &(&1.attributes["side"] == side))

  defp contract?(%Element{type: type}), do: SdmapSpec.Contract.concept(type) != nil
end
