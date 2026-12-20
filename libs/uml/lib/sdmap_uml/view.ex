# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.View do
  @moduledoc """
  Projects a map onto a view, as the specification's data model describes
  it ("Representation and views").

  A view (see `SdmapSdk.Output.Input`) selects layers and abstractions. An
  element is in the view if one of its layers is selected or it has no
  layers; an element that represents others (the `from` of a `represents`
  link) only if, in addition, one of its layers is a selected abstraction.
  Elements that are not in the view stay only as containers of elements
  that are. A client that a link names in `clients` is in the view if one
  of its layers is selected, without shadowing anything unless it is in
  the view as an abstraction as well.

  Representing elements in the view shadow what they represent: an element
  is hidden by the last element in the view on the chain of its
  representers (so the highest selected abstraction wins, and one that is
  not selected passes the element on to the ones above it), and so are its
  descendants. Links of hidden elements move to the element that hides
  them; links that then join an element to itself are dropped and equal
  links merged. A container whose contents were all hidden is hidden as
  well, so a package of beans does not stay behind empty. `represents`
  links are never part of the result.

  The result is sorted as in a map (elements by id, links by `from`, type
  and `to`), so it does not depend on the order of the input.
  """

  alias SdmapSdk.{Element, Link}

  @typedoc "A view: its name, the layers it selects and the abstractions it selects."
  @type t :: %{name: String.t(), layers: [String.t()], abstractions: [String.t()]}

  @doc "The elements and links that the view shows."
  @spec project([Element.t()], [Link.t()], t()) :: {[Element.t()], [Link.t()]}
  def project(elements, links, view) do
    {elements, links, _shadows} = project_with_shadows(elements, links, view)
    {elements, links}
  end

  @doc """
  As `project/3`, and in addition the shadowed elements: a map from the id
  of each element hidden by a representing element to the id of that
  element, which shows it in the view (a bean for its class and the
  class's members).
  """
  @spec project_with_shadows([Element.t()], [Link.t()], t()) ::
          {[Element.t()], [Link.t()], %{String.t() => String.t()}}
  def project_with_shadows(elements, links, view) do
    selected = MapSet.new(view.layers)
    abstractions = MapSet.new(view.abstractions)
    by_id = Map.new(elements, &{&1.id, &1})
    {represents, links} = Enum.split_with(links, &(&1.type == "represents"))
    representing = MapSet.new(represents, & &1.from)

    in_view? = fn e -> in_view?(e, selected, abstractions, representing) end
    representer = shadowers(represents, by_id, in_view?)
    clients = clients(links, selected, by_id)

    shadow = Map.new(elements, &{&1.id, shadower(&1, by_id, representer)})
    emptied = emptied(elements, shadow)

    visible =
      for e <- elements,
          shadow[e.id] == nil,
          not MapSet.member?(emptied, e.id),
          in_view?.(e) or MapSet.member?(clients, e.id),
          do: e.id

    kept = keep_containers(visible, by_id, shadow)

    elements =
      elements |> Enum.filter(&MapSet.member?(kept, &1.id)) |> Enum.sort_by(& &1.id)

    links =
      for l <- links,
          from = moved(l.from, shadow),
          to = moved(l.to, shadow),
          from != to,
          MapSet.member?(kept, from) and MapSet.member?(kept, to) do
        %{l | from: from, to: to}
      end
      |> Enum.sort_by(&Link.sort_key/1)
      |> Enum.dedup_by(&Link.sort_key/1)

    shadows = for {id, by} <- shadow, by != nil, into: %{}, do: {id, by}
    {elements, links, shadows}
  end

  # The clients that links name (`clients`) of a selected layer: in the
  # view so that what intercepts them runs on the calls through them,
  # without shadowing what they represent.
  defp clients(links, selected, by_id) do
    for %Link{attributes: %{"clients" => ids}} <- links,
        is_list(ids),
        id <- ids,
        e = by_id[id],
        e != nil,
        e.layers == [] or Enum.any?(e.layers, &MapSet.member?(selected, &1)),
        into: MapSet.new(),
        do: id
  end

  defp in_view?(e, selected, abstractions, representing) do
    (e.layers == [] or Enum.any?(e.layers, &MapSet.member?(selected, &1))) and
      (not MapSet.member?(representing, e.id) or
         Enum.any?(e.layers, &MapSet.member?(abstractions, &1)))
  end

  # The shadower of each represented element that has one: the last
  # element in the view on the chain of its representers. The map's rules
  # forbid circles and a second representer (but for the fragments of a
  # file); the walk is bounded all the same, so a broken map cannot hang
  # it.
  defp shadowers(represents, by_id, in_view?) do
    # The fragments of a document all represent its file: the first one
    # by id stands for it.
    up =
      for(
        l <- represents,
        Map.has_key?(by_id, l.from) and Map.has_key?(by_id, l.to),
        do: {l.to, l.from}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {to, froms} -> {to, Enum.min(froms)} end)

    steps = map_size(up)

    for {to, _} <- up,
        top = top(up[to], up, by_id, in_view?, nil, steps),
        top != nil,
        into: %{},
        do: {to, top}
  end

  defp top(nil, _up, _by_id, _in_view?, best, _steps), do: best
  defp top(_id, _up, _by_id, _in_view?, best, 0), do: best

  defp top(id, up, by_id, in_view?, best, steps) do
    best = if in_view?.(by_id[id]), do: id, else: best
    top(up[id], up, by_id, in_view?, best, steps - 1)
  end

  # The element that hides `e`: the representer of `e` or of its nearest
  # represented ancestor, if that representer is in the view.
  defp shadower(nil, _by_id, _representer), do: nil

  defp shadower(e, by_id, representer) do
    case Map.fetch(representer, e.id) do
      {:ok, from} -> from
      :error -> shadower(e.parent && by_id[e.parent], by_id, representer)
    end
  end

  defp moved(id, shadow), do: shadow[id] || id

  # Elements that have children, all of them shadowed or emptied themselves.
  defp emptied(elements, shadow) do
    children = Enum.group_by(elements, & &1.parent, & &1.id)

    Enum.reduce(elements, %{}, fn e, memo -> emptied?(e.id, children, shadow, memo) |> elem(1) end)
    |> Enum.filter(fn {_id, emptied?} -> emptied? end)
    |> MapSet.new(fn {id, _} -> id end)
  end

  defp gone?(id, children, shadow, memo) do
    if shadow[id] != nil, do: {true, memo}, else: emptied?(id, children, shadow, memo)
  end

  defp emptied?(id, children, shadow, memo) do
    case Map.fetch(memo, id) do
      {:ok, v} ->
        {v, memo}

      :error ->
        kids = Map.get(children, id, [])

        {all_gone, memo} =
          Enum.reduce(kids, {kids != [], memo}, fn kid, {acc, memo} ->
            {gone, memo} = gone?(kid, children, shadow, memo)
            {acc and gone, memo}
          end)

        v = shadow[id] == nil and all_gone
        {v, Map.put(memo, id, v)}
    end
  end

  # The visible elements and their ancestors, which hold them. An ancestor
  # that is itself hidden by shadowing holds nothing, since a shadowed
  # element's descendants are shadowed too.
  defp keep_containers(visible, by_id, shadow) do
    Enum.reduce(visible, MapSet.new(), fn id, kept -> ancestors(id, by_id, shadow, kept) end)
  end

  defp ancestors(nil, _by_id, _shadow, kept), do: kept

  defp ancestors(id, by_id, shadow, kept) do
    cond do
      MapSet.member?(kept, id) -> kept
      shadow[id] != nil -> kept
      true -> ancestors(by_id[id].parent, by_id, shadow, MapSet.put(kept, id))
    end
  end
end
