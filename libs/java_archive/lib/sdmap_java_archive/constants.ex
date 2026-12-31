# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Constants do
  @moduledoc """
  Which static fields hold one value for good. Code that compares a value
  with a static field asks for a constant only if that field is final, such
  as a constant of an enum: any other may have changed since the code read
  it. The class that tells it may be in another archive than the code.
  """

  alias SdmapSdk.Element

  # Classes of the JDK that are no list of constants.
  @values ~r/^java\.(lang\.\w+|math\.Big\w+|awt\.Color|util\.Locale|time\.(Duration|Instant|Local\w+|Offset\w+|Period|ZoneOffset))#/

  @doc """
  The elements with `when` on the edges of their control flows only where it
  names no static field, or one that is final: by the classes among
  `elements`, in each of them where several have the name. The public static
  fields of the JDK are, but those of numbers, dates and the like, such as
  `Boolean.TRUE` or `BigDecimal.ZERO`, are some of many values, not one of a list.
  """
  @spec only_final([Element.t()]) :: [Element.t()]
  def only_final(elements) do
    final =
      for %Element{type: "unit", key: class, attributes: %{"fields" => fields}} <- elements,
          %{"name" => name} = field <- fields,
          reduce: %{} do
        acc -> Map.update(acc, "#{class}##{name}", final?(field), &(&1 and final?(field)))
      end

    Enum.map(elements, &with_final(&1, final))
  end

  # What stays as it is keeps its place in memory.
  defp with_final(%{attributes: %{"control_flow" => %{"edges" => edges} = flow} = a} = e, final) do
    case Enum.map(edges, &checked(&1, final)) do
      ^edges -> e
      left -> %{e | attributes: %{a | "control_flow" => %{flow | "edges" => left}}}
    end
  end

  defp with_final(element, _final), do: element

  defp final?(field), do: "final" in (field["access"] || [])

  defp checked(%{"when" => holds} = edge, final) do
    if Enum.all?([holds["tests"] | holds["in"] || holds["not_in"]], &constant?(&1, final)),
      do: edge,
      else: Map.delete(edge, "when")
  end

  defp checked(edge, _final), do: edge

  defp constant?(%{"static" => "java." <> _ = field}, _final), do: not (field =~ @values)
  defp constant?(%{"static" => field}, final), do: Map.get(final, field, false)
  defp constant?(%{"one_of" => values}, final), do: Enum.all?(values, &constant?(&1, final))
  defp constant?(_value, _final), do: true
end
