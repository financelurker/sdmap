# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.View do
  @moduledoc """
  The views of `sdmap query --view`: what a query sees of the map in a view.

  The views are those of the web map (`SdmapCore.Build.views/3`): the
  configuration's `views`, or without them `augmented` (all abstractions)
  and `code` (none). Without `--view`, a query uses the first one, as the
  web map does.

  A view shows two things:

    1. The map projected onto the view, exactly as the web map projects it
       (`SdmapUml.View.project/3`): elements outside the view's layers are
       left out, and a selected abstraction (a Spring bean) shadows the
       element it represents (its class) and that element's members.
    2. Of the code, only what other code may use: a type or member that
       has `access` attributes is shown only if it is `public` or
       `protected` (or a method that runs as cross-cutting behaviour, the
       `from` of an `intercepts` link, such as a package-private JPA
       callback), is neither `synthetic` nor a `bridge` method, and its
       type is shown. Lambdas are private synthetic methods and drop out
       with that. Elements without `access` (artifacts, packages,
       contracts, tables) are shown if their parent is.

  Links are kept where both ends are shown. A call into a hidden
  function (a private method, a lambda, a bridge, a method of a hidden
  type) is followed through it, as the sequence diagrams inline lambdas:
  the caller calls what the hidden function calls, down to the next
  shown function, so the calls of `links` do not break off
  there (`chain` follows the whole map, and asks `shown/3` what to show of it). The calls of a hidden function count at the place where it is
  called (`order`, and `lines`: the lines of the shown function's code
  at which it calls the hidden function), and such a call takes its
  other attributes, such as
  `dispatch` and `heuristic`, from the call of the shown function. Where
  several calls become one link this way, or because a bean shadows the
  methods that make them, the link reaches what they reach together (see
  `SdmapCore.Query.Dispatched`). What a
  hidden function does besides calling (`reads`, `writes`, `requests`,
  `publishes`, `requires`, `uses`, `renders`, `reads_resource`,
  `reads_config`) the shown function does through it: it gets those
  links, with their attributes, unless it has the same link itself. Their
  `lines` are those of the call of the hidden function too, not those of
  the hidden function's code, so that they stand at the place of that
  call (`SdmapReach.Flow.in_order/3`). The
  result is sorted like the projection, so it does not depend on the
  order of the input.
  """

  alias SdmapCore.Query.Dispatched
  alias SdmapSdk.{Element, Link}

  @typedoc "A resolved view, as `SdmapCore.Build.views/3` gives it."
  @type t :: SdmapSdk.Output.Input.view()

  @shown ["public", "protected"]
  @hidden ["synthetic", "bridge"]
  # What a function does when it runs, besides its calls.
  @effects ~w(reads writes requests publishes requires uses renders reads_resource reads_config)

  @doc """
  The view named `name` among `views`, or the first one without a name.
  `{:error, message}` for a name that is not one of them.
  """
  @spec select([t()], String.t() | nil) :: {:ok, t()} | {:error, String.t()}
  def select([first | _], nil), do: {:ok, first}

  def select(views, name) do
    case Enum.find(views, &(&1.name == name)) do
      nil -> {:error, "--view must be one of #{Enum.map_join(views, ", ", & &1.name)}"}
      view -> {:ok, view}
    end
  end

  @doc """
  What a chain through the whole map shows of an element in `view`
  (`t:SdmapCore.Query.Chain.shown/0`), where `in?` says whether `project/3` gives the element
  with an id: a function of the view's layers that it hides is followed, one that the compiler
  made for other code, such as a lambda, as a part of that.
  """
  @spec shown(Element.t(), t(), (String.t() -> boolean())) :: SdmapCore.Query.Chain.shown()
  def shown(%Element{id: id, layers: layers} = element, view, in?) do
    cond do
      in?.(id) -> :yes
      element.type != "function" or (layers != [] and layers -- view.layers == layers) -> :no
      Enum.any?(List.wrap(element.attributes["access"]), &(&1 in @hidden)) -> :part
      true -> :hidden
    end
  end

  @doc "The elements and links that a query sees in `view`."
  @spec project([Element.t()], [Link.t()], t()) :: {[Element.t()], [Link.t()]}
  def project(elements, links, view) do
    {elements, links, _shadows} = project_with_shadows(elements, links, view)
    {elements, links}
  end

  @doc """
  As `project/3`, and in addition the elements that the view shadows (see
  `SdmapUml.View.project_with_shadows/3`): what shows a method of a bean's
  class in `chain`.
  """
  @spec project_with_shadows([Element.t()], [Link.t()], t()) ::
          {[Element.t()], [Link.t()], %{String.t() => String.t()}}
  def project_with_shadows(elements, links, view) do
    {elements, projected, shadows} = SdmapUml.View.project_with_shadows(elements, links, view)
    links = joined(projected, links, shadows)
    by_id = Map.new(elements, &{&1.id, &1})
    runs = for %Link{type: "intercepts", from: from} <- links, into: MapSet.new(), do: from
    usable? = &usable?(&1, runs)
    {shown, _memo} = Enum.reduce(elements, {MapSet.new(), %{}}, &mark(&1, by_id, usable?, &2))

    kept? = &MapSet.member?(shown, &1)

    hidden =
      for %Element{type: "function"} = e <- elements,
          not kept?.(e.id),
          into: MapSet.new(),
          do: e.id

    calls =
      links
      |> Enum.filter(&(&1.type == "calls"))
      |> Enum.group_by(& &1.from)
      |> Map.new(fn {from, ls} -> {from, Enum.sort_by(ls, &{order(&1), &1.to})} end)

    effects =
      links
      |> Enum.filter(&(&1.type in @effects and MapSet.member?(hidden, &1.from) and kept?.(&1.to)))
      |> Enum.group_by(& &1.from)
      |> Map.new(fn {from, ls} -> {from, Enum.sort_by(ls, &{&1.type, &1.to})} end)

    # The shown functions that call a hidden one get their calls as the
    # code makes them, those of hidden functions inlined, and what the
    # hidden functions do.
    inlined =
      for {from, ls} <- calls,
          kept?.(from),
          Enum.any?(ls, &MapSet.member?(hidden, &1.to)),
          into: %{},
          do: {from, inline(by_id[from], calls, effects, hidden, kept?, by_id)}

    links =
      links
      |> Enum.filter(&(kept?.(&1.from) and kept?.(&1.to)))
      |> Enum.reject(&(&1.type == "calls" and Map.has_key?(inlined, &1.from)))
      |> Kernel.++(Enum.flat_map(inlined, fn {_from, ls} -> ls end))
      |> Enum.sort_by(&Link.sort_key/1)
      |> Enum.dedup_by(&Link.sort_key/1)

    {Enum.filter(elements, &kept?.(&1.id)), links, shadows}
  end

  # Where an element shadows others, the projection makes one link of
  # their links to the same element: a call reaches what all of them reach
  # (see `SdmapCore.Query.Dispatched.merged/3`).
  defp joined(projected, _links, shadows) when shadows == %{}, do: projected

  defp joined(projected, links, shadows) do
    joined =
      links
      |> Enum.filter(&(&1.type in ["calls" | @effects]))
      |> Enum.group_by(
        &{&1.type, Map.get(shadows, &1.from, &1.from), Map.get(shadows, &1.to, &1.to)}
      )

    Enum.map(projected, fn
      %Link{type: type} = l when type in ["calls" | @effects] ->
        merged = Dispatched.merged(l.attributes, joined[{type, l.from, l.to}], l.to)
        %{l | attributes: merged}

      l ->
        l
    end)
  end

  # The calls of a shown function to shown functions, in the order of the
  # code, through hidden functions, and what the hidden functions do: each
  # link once, at its first place, with the attributes found there and
  # `dispatch` if any of its places has it, `heuristic` only if all have it.
  # The `lines` and `nodes` of what a hidden function does are those of its
  # own code, so it gets those at which the shown function calls the hidden
  # one.
  defp inline(%Element{id: from} = shown, calls, effects, hidden, kept?, by_id) do
    lines = fn id -> calls_at(shown, by_id[id]) end

    {found, _seen} =
      walk(calls[from], {from, nil, lines, false}, calls, effects, hidden, kept?, {[], %{}})

    found = Enum.reverse(found)
    all = Enum.group_by(found, &{&1.type, &1.to})

    found
    |> Enum.uniq_by(&{&1.type, &1.to})
    |> Enum.map_reduce(0, fn first, i ->
      attributes =
        first.attributes
        |> flags(all[{first.type, first.to}])
        |> Dispatched.merged(all[{first.type, first.to}], first.to)

      if first.type == "calls",
        do: {%{first | from: from, attributes: Map.put(attributes, "order", i)}, i + 1},
        else: {%{first | from: from, attributes: attributes}, i}
    end)
    |> elem(0)
  end

  # `at`: the lines and nodes of the shown function that call the hidden
  # function that the walk is in (nil in the shown function itself); then whether the
  # code gets there only under a condition. `seen` has 1 for a function found so, else 0.
  defp walk(ls, {from, at, _lines, only_if?} = place, calls, effects, hidden, kept?, acc) do
    Enum.reduce(ls, acc, fn l, {found, seen} = acc ->
      here = if only_if? or Dispatched.conditional?(l), do: 1, else: 0

      cond do
        kept?.(l.to) and (l.from == from or l.to != from) ->
          {[l |> at(at) |> Dispatched.conditional(only_if?) | found], seen}

        # Once more where it surely runs, if it was found under a condition.
        MapSet.member?(hidden, l.to) and Map.get(seen, l.to, 2) > here ->
          below(l.to, put_elem(place, 3, here == 1), calls, effects, hidden, kept?, acc)

        true ->
          acc
      end
    end)
  end

  # What the hidden function `id` does and calls.
  defp below(id, {_from, at, lines, only_if?} = place, calls, effects, hidden, kept?, acc) do
    {found, seen} = acc
    at = at || lines.(id)
    done = for e <- Map.get(effects, id, []), do: e |> at(at) |> Dispatched.conditional(only_if?)
    acc = {Enum.reverse(done, found), Map.put(seen, id, if(only_if?, do: 1, else: 0))}
    walk(Map.get(calls, id, []), put_elem(place, 1, at), calls, effects, hidden, kept?, acc)
  end

  defp at(link, nil), do: link

  defp at(link, at) do
    known = Map.reject(at, fn {_key, numbers} -> numbers == [] end)
    choices = choices(link.attributes, at["nodes"])
    known = if choices == [], do: known, else: Map.put(known, "choices", choices)

    %{
      link
      | attributes: link.attributes |> Map.drop(["choices" | Map.keys(at)]) |> Map.merge(known)
    }
  end

  # What the code of a hidden function chooses, at the nodes `at` of the shown one that call it:
  # none if a place of the link there makes no choice. What tells it stands in the hidden code.
  defp choices(%{"choices" => choices, "nodes" => nodes}, at) do
    if nodes -- Enum.map(choices, & &1["node"]) == [],
      do:
        for(
          node <- at,
          choice <- choices,
          uniq: true,
          do: choice |> Map.take(["choice", "of", "texts"]) |> Map.put("node", node)
        ),
      else: []
  end

  defp choices(_attributes, _at), do: []

  # The lines and nodes at which the code of a function calls another one.
  defp calls_at(%Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}, %Element{} = to)
       when is_list(nodes) do
    calls =
      for {%{"kind" => "call", "method" => key} = node, i} <- Enum.with_index(nodes),
          key == to.key,
          do: {i, node["line"]}

    lines = for {_i, line} <- calls, is_integer(line), do: line
    %{"lines" => lines |> Enum.uniq() |> Enum.sort(), "nodes" => Enum.map(calls, &elem(&1, 0))}
  end

  defp calls_at(_from, _to), do: %{"lines" => [], "nodes" => []}

  defp flags(attributes, all) do
    attributes
    |> put_flag("dispatch", Enum.any?(all, &(&1.attributes["dispatch"] == true)))
    |> put_flag("heuristic", Enum.all?(all, &(&1.attributes["heuristic"] == true)))
  end

  defp put_flag(attributes, key, true), do: Map.put(attributes, key, true)
  defp put_flag(attributes, key, false), do: Map.delete(attributes, key)

  defp order(%Link{attributes: %{"order" => order}}) when is_integer(order), do: order
  defp order(_link), do: 0

  defp mark(e, by_id, usable?, {shown, memo}) do
    {yes, memo} = shown?(e, by_id, usable?, memo)
    {if(yes, do: MapSet.put(shown, e.id), else: shown), memo}
  end

  # Whether an element is shown: it is usable itself and so is its parent.
  # A parent outside the projection (a container left out) does not hide it.
  defp shown?(nil, _by_id, _usable?, memo), do: {true, memo}

  defp shown?(e, by_id, usable?, memo) do
    case Map.fetch(memo, e.id) do
      {:ok, yes} ->
        {yes, memo}

      :error ->
        {parent, memo} = shown?(e.parent && by_id[e.parent], by_id, usable?, memo)
        yes = parent and usable?.(e)
        {yes, Map.put(memo, e.id, yes)}
    end
  end

  defp usable?(%Element{id: id, attributes: %{"access" => access}}, runs) when is_list(access),
    do:
      (Enum.any?(access, &(&1 in @shown)) or MapSet.member?(runs, id)) and
        not Enum.any?(access, &(&1 in @hidden))

  defp usable?(_element, _runs), do: true
end
