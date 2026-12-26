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
  """

  alias SdmapCore.Query.Flow
  alias SdmapSdk.Aspect.Index, as: Resolver
  alias SdmapSdk.{Element, Link}

  @typedoc "A step of a chain: the link followed, the element reached, whether by dispatch."
  @type step :: {Link.t(), Element.t(), boolean()}

  @typedoc """
  How the index is read (`t:SdmapSdk.Aspect.Index.access/0`), with an
  optional `resolve` that stands for `SdmapSdk.Aspect.Index.resolve/2`,
  such as one that keeps what it resolved.
  """
  @type access :: %{
          required(:element) => (String.t() -> Element.t() | nil),
          required(:intercepts_to) => (String.t() -> [Link.t()]),
          required(:represented_by) => (String.t() -> [String.t()]),
          optional(:mapped_by) => (String.t() -> [String.t()]),
          optional(:resolve) => (String.t() -> [Link.t()])
        }

  @doc """
  The `steps` from `from` as a chain follows them: without those that
  are scoped to entities (`unscoped/1`), each with the code that
  intercepts it (`around/3`) and the callbacks of its data
  (`lifecycle/3`, with `scoped`), in the order of the code of `from`
  (`SdmapCore.Query.Flow.in_order/3`). `reads` are sorted in with them:
  for each read of stored data, its step with what belongs to it.
  """
  @spec woven([step()], Element.t(), access(), (String.t() -> [step()]), [[step()]]) :: [step()]
  def woven(steps, from, access, scoped, reads \\ []) do
    own =
      for step <- unscoped(steps),
          do: {elem(step, 0), [step] |> around(from, access) |> lifecycle(access, scoped)}

    # The steps carry most of the elements they lead to, so that their
    # keys need no reading.
    keys = for {_link, %Element{id: id, key: key}, _dispatch} <- steps, into: %{}, do: {id, key}

    key = fn id ->
      with nil <- keys[id], %Element{key: key} <- access.element.(id), do: key
    end

    (own ++ for([step | _] = read <- reads, do: {elem(step, 0), read}))
    |> Flow.in_order(from.attributes["control_flow"], key)
    |> Enum.flat_map(&elem(&1, 1))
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
        links -> framed(step, Resolver.runs(links), access)
      end
    end)
  end

  defp framed({link, target, dispatch}, {links, place}, access) do
    {first, later} = Enum.split_with(links, &before?(elem(&1, 0)))

    interceptions(first, access) ++
      [{marked(link, place), target, dispatch}] ++ interceptions(later, access)
  end

  defp interceptions(links, access) do
    for {l, runs} <- links,
        code = access.element.(l.from),
        code != nil,
        do: {marked(l, runs), code, false}
  end

  # The link of a step that may not run says so in the attribute `runs`,
  # which only the steps of a chain have, not the map.
  defp marked(link, :always), do: link

  defp marked(link, runs),
    do: %{link | attributes: Map.put(link.attributes, "runs", Atom.to_string(runs))}

  @doc """
  Whether a step along `link` runs, as `around/3` found it: `:never` or
  `:possible` where code that intercepts it does not (always) go on to it,
  or for code that itself may not run, else `:always`.
  """
  @spec runs(Link.t()) :: Resolver.runs()
  def runs(%Link{attributes: %{"runs" => "never"}}), do: :never
  def runs(%Link{attributes: %{"runs" => "possible"}}), do: :possible
  def runs(%Link{}), do: :always

  @doc """
  The steps out of a method, as `woven/5` gives them, by place:
  `{before, step, later}` with the code in front of each step that
  intercepts it (`before` and `around`) and that behind it.
  """
  @spec by_place([step()]) :: [{[step()], step(), [step()]}]
  def by_place(steps) do
    {places, _before} =
      Enum.reduce(steps, {[], []}, fn {link, _target, _dispatch} = step, {places, before} ->
        case {link.type == "intercepts", places} do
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

  defp before?(%Link{attributes: a}), do: (a["phase"] || "around") in ["before", "around"]

  @doc "The steps without those that never run (`runs/1`)."
  @spec running([step()]) :: [step()]
  def running(steps), do: Enum.reject(steps, fn {link, _, _} -> runs(link) == :never end)

  @doc """
  The `intercepts` links that run where a step along `link` from `from`
  reaches `target`, from the outside in.
  """
  @spec interceptors(Link.t(), Element.t(), Element.t(), access()) :: [Link.t()]
  def interceptors(link, %Element{type: "function"} = target, from, access) do
    offered =
      if contract?(from),
        do: access |> resolve(link.to) |> side("in"),
        else: []

    caller = if from.type == "function", do: from.parent

    own =
      access
      |> resolve(target.id)
      |> Enum.filter(&Resolver.passes?(&1, caller, target.parent))

    Resolver.outside_in(offered ++ own)
  end

  def interceptors(link, %Element{} = target, from, access) do
    if contract?(target) and not contract?(from),
      do: Resolver.outgoing(access, %{link | to: target.id}),
      else: []
  end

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
      entities = entities(link)

      code(before, access, possible, scoped, entities) ++
        [step] ++ code(later, access, possible, scoped, entities)
    end)
  end

  defp code(links, access, possible, scoped, entities) do
    for l <- links,
        code = access.element.(l.from),
        code != nil,
        step <- [{l, code, possible} | for_entities(scoped.(code.id), entities, possible)],
        do: step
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
