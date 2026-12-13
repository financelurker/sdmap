# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.View do
  @moduledoc """
  Projects a map onto a view, as the specification's data model describes
  it ("Representation and views").

  A view (see `SdmSdk.Output.Input`) selects layers. An element is in the
  view if one of its layers is selected or it has no layers. Elements that
  are not in the view stay only as containers of elements that are.

  Without shadowing, elements that represent others (the `from` of a
  `represents` link) are left out, so the code is shown as it is. With
  shadowing, an element in the view that represents others hides them and
  their descendants, and the links of hidden elements move to it; links
  that then join an element to itself are dropped and equal links merged.
  A container whose contents were all hidden is hidden as well, so a
  package of beans does not stay behind empty. `represents` links are never
  part of the result.

  The result is sorted as in a map (elements by id, links by `from`, type
  and `to`), so it does not depend on the order of the input.
  """

  alias SdmSdk.{Element, Link}

  @typedoc "A view: its name, the layers it selects, and whether representing elements shadow."
  @type t :: %{name: String.t(), layers: [String.t()], shadow: boolean()}

  @doc "The elements and links that the view shows."
  @spec project([Element.t()], [Link.t()], t()) :: {[Element.t()], [Link.t()]}
  def project(elements, links, view) do
    selected = MapSet.new(view.layers)
    by_id = Map.new(elements, &{&1.id, &1})
    {represents, links} = Enum.split_with(links, &(&1.type == "represents"))
    representing = MapSet.new(represents, & &1.from)

    in_view? = fn e -> in_view?(e, selected, representing, view.shadow) end
    representer = if view.shadow, do: representers(represents, by_id, in_view?), else: %{}

    shadow = Map.new(elements, &{&1.id, shadower(&1, by_id, representer)})
    emptied = emptied(elements, shadow)

    visible =
      for e <- elements,
          shadow[e.id] == nil,
          not MapSet.member?(emptied, e.id),
          in_view?.(e),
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

    {elements, links}
  end

  defp in_view?(e, selected, representing, shadow?) do
    (e.layers == [] or Enum.any?(e.layers, &MapSet.member?(selected, &1))) and
      (shadow? or not MapSet.member?(representing, e.id))
  end

  # The representer of each represented element, if it is in the view.
  defp representers(represents, by_id, in_view?) do
    for l <- represents,
        from = by_id[l.from],
        from != nil and in_view?.(from),
        Map.has_key?(by_id, l.to),
        into: %{},
        do: {l.to, l.from}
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
