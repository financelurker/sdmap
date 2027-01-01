# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Together do
  @moduledoc """
  Which JARs of a map may run in one JVM, so that code of one can meet code of another.

  An analyzer of a framework looks at these together, and at those of other
  applications on their own: what one application sets up, such as a bean, does not
  count for another, and what it gives stays the same when another one changes.
  """

  alias SdmapReach.CalleesFirst
  alias SdmapSdk.{Element, Link}

  # What brings all that it runs with.
  @complete ["spring-boot", "war", "ear"]

  @doc """
  The sources of the `artifacts` that may run together, sorted. `bundled` has pairs of a
  source and one that bundles it. Two are together too if a link leads from an element of
  one to an element of the other. All are together if one is neither bundled nor a
  complete application, as nothing tells which of the others it runs with. Takes time by
  the number of `elements` and `links`.
  """
  @spec groups([Element.t()], [{String.t(), String.t()}], [Element.t()], [Link.t()]) ::
          [[String.t(), ...]]
  def groups([], _bundled, _elements, _links), do: []

  def groups(artifacts, bundled, elements, links) do
    inside = MapSet.new(bundled, &elem(&1, 0))
    own = artifacts |> Enum.map(& &1.source) |> Enum.sort()

    if Enum.all?(artifacts, &(&1.attributes["layout"] in @complete or &1.source in inside)),
      do: joined(own, bundled ++ linked(MapSet.new(own), elements, links)),
      else: [own]
  end

  defp linked(own, elements, links) do
    of = for e <- elements, e.source in own, into: %{}, do: {e.id, e.source}
    for l <- links, a = of[l.from], b = of[l.to], a != b, uniq: true, do: {a, b}
  end

  defp joined(own, pairs) do
    both = pairs ++ for {a, b} <- pairs, do: {b, a}
    steps = Enum.group_by(both, &elem(&1, 0), &elem(&1, 1))
    for {group, _cyclic?} <- CalleesFirst.order(own, steps), do: group
  end
end
