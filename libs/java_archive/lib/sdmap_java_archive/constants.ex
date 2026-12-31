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
  The elements with what their control flows ask of values (`when`, `by_way`) only where
  that names no static field, or one that is final: by the classes among
  `elements`, in each of them where several have the name. The public static
  fields of the JDK are, but those of numbers, dates and the like, such as
  `Boolean.TRUE` or `BigDecimal.ZERO`, are some of many values, not one of a list. What
  `equals` tells of a constant holds for those of an enum.
  """
  @spec only_final([Element.t()]) :: [Element.t()]
  def only_final(elements) do
    known =
      for %Element{type: "unit", key: class, attributes: %{"fields" => fields} = a} <- elements,
          fields = Enum.map(fields, &{"#{class}##{&1["name"]}", is(&1)}),
          {name, is} <- [{class, a["kind"] == "enum"} | fields],
          reduce: %{} do
        acc -> Map.update(acc, name, is, &if(&1 == is, do: is))
      end

    Enum.map(elements, &with_final(&1, known))
  end

  # `:enum` for a constant of an enum, else whether the field is final.
  defp is(%{"access" => access}), do: if("enum" in access, do: :enum, else: "final" in access)
  defp is(_field), do: false

  # What stays as it is keeps its place in memory.
  defp with_final(%{attributes: %{"control_flow" => %{"edges" => _} = flow} = a} = e, known) do
    left =
      for key <- ["edges", "nodes"],
          into: flow,
          do: {key, Enum.map(flow[key], &checked(&1, known, flow["nodes"]))}

    if left == flow, do: e, else: %{e | attributes: %{a | "control_flow" => left}}
  end

  defp with_final(element, _known), do: element

  # What does not hold of the value may still tell where the constant of a caller leads.
  defp checked(%{"when" => %{} = holds} = edge, known, nodes) do
    cond do
      holds?(holds, known) -> %{edge | "when" => told(holds)}
      given?(holds, known, nodes) -> edge |> Map.delete("when") |> Map.put("given", told(holds))
      true -> Map.delete(edge, "when")
    end
  end

  # Without the questions about it, a way still tells what it returns.
  defp checked(%{"by_way" => ways} = node, known, _nodes) do
    ways =
      for w <- ways, not Enum.any?(w["when"], &never?(&1, known)) do
        %{w | "when" => for(q <- w["when"], not aside?(q) and holds?(q, known), do: told(q))}
      end

    if Enum.all?(ways, &constant?(&1["value"], known)) and Enum.any?(ways, &(&1["when"] != [])),
      do: %{node | "by_way" => ways},
      else: Map.delete(node, "by_way")
  end

  defp checked(at, _known, _nodes), do: at

  defp given?(holds, known, nodes) do
    answers = holds["in"] || holds["not_in"]

    from_caller?(holds["tests"], nodes) and
      Enum.all?(
        answers,
        &(is_map_key(&1, "constant") or known[&1["static"]] in [true, :enum, nil])
      )
  end

  defp from_caller?(%{"parameter" => _}, _nodes), do: true
  defp from_caller?(%{"field" => _, "of" => %{"this" => true}}, _nodes), do: true

  defp from_caller?(%{"node" => i}, nodes),
    do: match?(%{"kind" => "read", "of" => %{"this" => true}}, Enum.at(nodes, i))

  defp from_caller?(_value, _nodes), do: false

  defp holds?(holds, known),
    do: Enum.all?([holds["tests"] | holds["in"] || holds["not_in"]], &constant?(&1, known))

  # What a way asks of constants only (`SdmapJavaArchive.Asked`): of an enum, they are not
  # the same, so no value takes this way.
  defp aside?(%{"tests" => %{"one_of" => some}}), do: constants?(some, fn _ -> true end)
  defp aside?(_holds), do: false

  defp never?(%{"tests" => %{"one_of" => some}, "in" => others}, known),
    do: some -- others == some and constants?(some ++ others, &(known[&1] == :enum))

  defp never?(_holds, _known), do: false

  defp constants?(values, static?) do
    Enum.all?(values, fn
      %{"static" => field} -> static?.(field)
      value -> is_map_key(value, "constant")
    end)
  end

  defp told(holds) do
    for {how, answers} when is_list(answers) <- holds,
        into: holds,
        do: {how, Enum.map(answers, &if(is_map(&1), do: Map.delete(&1, "equal"), else: &1))}
  end

  defp constant?(%{"static" => field, "equal" => true}, known), do: known[field] == :enum
  defp constant?(%{"static" => "java." <> _ = field}, _known), do: not (field =~ @values)
  defp constant?(%{"static" => field}, known), do: known[field] in [true, :enum]
  defp constant?(%{"one_of" => values}, known), do: Enum.all?(values, &constant?(&1, known))
  defp constant?(%{"each" => class}, known), do: known[class] == true
  defp constant?(%{"of" => %{"each" => _} = each}, known), do: constant?(each, known)
  defp constant?(_value, _known), do: true
end
