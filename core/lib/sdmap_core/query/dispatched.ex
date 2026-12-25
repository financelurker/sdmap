# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Dispatched do
  @moduledoc """
  The methods that the dispatched calls of a map may reach, for the
  queries: `mark/2` puts on each `calls` link with `dispatch: true` what
  `SdmapReach.Dispatch.reached/2` has for it, the ids of the methods that
  the places in the caller's code reach together, as outputs that draw
  the code show them. A link that it has nothing for stays as it is, and
  a query then follows every method that overrides or implements the
  called one, as the specification says.

  The mark is no attribute of the map: it travels on the links from the
  whole map through the projection of a view (which must keep it and join
  it where it makes one link of several, see `merged/3`) into the index,
  where `split/1` takes it off the links again.

  A second mark travels with it as far as the links stay apart: the ids
  of the methods that such a call reaches for sure
  (`SdmapReach.Dispatch.certain/2`), which `certain/1` reads.
  """

  alias SdmapReach.Dispatch
  alias SdmapSdk.{Element, Link}

  @mark "sdmap.reaches"
  @certain "sdmap.certain"

  @doc """
  The links of the whole map, the dispatched `calls` links marked with the
  ids of the methods they may reach. Links that are marked already stay.
  """
  @spec mark([Element.t()], [Link.t()]) :: [Link.t()]
  def mark(elements, links) do
    index = Dispatch.index(elements, links, Dispatch.implementations(elements, links))
    reached = Dispatch.reached(index, elements)
    certain = Dispatch.certain(index, links)

    Enum.map(links, fn
      %Link{type: "calls", attributes: %{"dispatch" => true} = a} = l
      when not is_map_key(a, @mark) ->
        at = {l.from, l.to}
        %{l | attributes: a |> marked(@mark, reached[at]) |> marked(@certain, certain[at])}

      l ->
        l
    end)
  end

  defp marked(attributes, _mark, nil), do: attributes
  defp marked(attributes, mark, ids), do: Map.put(attributes, mark, ids)

  @doc "What the dispatched calls of marked links reach for sure, by the `from` and `to` of the link."
  @spec certain([Link.t()]) :: %{{String.t(), String.t()} => [String.t()]}
  def certain(links) do
    for %Link{attributes: %{@certain => ids}} = l <- links, into: %{}, do: {{l.from, l.to}, ids}
  end

  @doc """
  The links without their marks, and the marks: the ids of the methods a
  dispatched call may reach, by the `from` and `to` of its link.
  """
  @spec split([Link.t()]) :: {[Link.t()], %{{String.t(), String.t()} => [String.t()]}}
  def split(links) do
    Enum.map_reduce(links, %{}, fn
      %Link{attributes: %{@mark => ids} = a} = l, acc ->
        {%{l | attributes: Map.drop(a, [@mark, @certain])}, Map.put(acc, {l.from, l.to}, ids)}

      %Link{attributes: %{@certain => _} = a} = l, acc ->
        {%{l | attributes: Map.delete(a, @certain)}, acc}

      l, acc ->
        {l, acc}
    end)
  end

  @doc """
  The `attributes` of a link that stands for the calls `links` of the
  method `to`, with the mark of them all: what the dispatched ones reach
  together, and the method itself for a call that is not dispatched. No
  mark if one of the dispatched calls has none, or if the link itself is
  not dispatched; never the mark of what a call reaches for sure.
  """
  @spec merged(map(), [Link.t()], String.t()) :: map()
  def merged(attributes, links, to), do: attributes |> Map.delete(@certain) |> reaching(links, to)

  defp reaching(%{"dispatch" => true} = attributes, links, to) do
    ids =
      Enum.reduce_while(links, [], fn
        %Link{attributes: %{"dispatch" => true, @mark => ids}}, acc -> {:cont, ids ++ acc}
        %Link{attributes: %{"dispatch" => true}}, _acc -> {:halt, nil}
        _direct, acc -> {:cont, [to | acc]}
      end)

    if ids != nil and Enum.any?(links, &is_map_key(&1.attributes, @mark)),
      do: Map.put(attributes, @mark, ids |> Enum.uniq() |> Enum.sort()),
      else: Map.delete(attributes, @mark)
  end

  defp reaching(attributes, _links, _to), do: Map.delete(attributes, @mark)
end
