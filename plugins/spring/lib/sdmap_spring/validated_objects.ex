# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ValidatedObjects do
  @moduledoc """
  The validation of objects behind `@Valid`, each as an interceptor of its
  own (`aspect spring validation com.shop.Order`, with the groups it is for):

      void place(@Valid Order order)

      Validation of Order   intercepts   OrderService.place
      SkuValidator.isValid  intercepts   Validation of Order
      Validation of Address intercepts   Validation of Order

  The readers of method validation and of handler methods link it to each
  method (`element/2`); `complete/3` then adds what runs in it, once for each
  object (`SdmapJavaFlow.Constraints.objects/2`).
  """

  alias SdmapJavaFlow.Constraints
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSpring.Java

  @doc "The interceptor for the validation of an object."
  @spec element(Element.t(), Constraints.object()) :: Element.t()
  def element(artifact, object) do
    artifact
    |> Aspect.framework_interceptors([interceptor(object)], %{})
    |> Enum.find(&Aspect.provided?/1)
  end

  defp interceptor({:object, type, groups}) do
    of = if groups == [], do: type, else: "#{type} (#{Enum.join(groups, ", ")})"
    short = type |> String.split(".") |> List.last()
    names = for g <- groups, do: g |> String.split(".") |> List.last()
    name = if names == [], do: short, else: "#{short} (#{Enum.join(names, ", ")})"

    %{
      framework: "spring",
      concern: "validation",
      of: of,
      name: "Validation of " <> name,
      mechanism: nil
    }
  end

  @doc """
  The `links` with those of the validations of the `objects`, and the
  elements for these. A link from an object for which no rule counts is left
  out. Where a link says that the check behind it lets nothing pass
  (`proceeds`), it says so for an object only as far as its checks do.
  """
  @spec complete(Java.t(), [Link.t()], [Constraints.object()]) :: {[Element.t()], [Link.t()]}
  def complete(_java, links, []), do: {[], links}

  def complete(%{artifact: artifact} = java, links, objects) do
    found = Constraints.objects(java.constraints, objects)
    left_out = for o <- objects, not is_map_key(found, o), into: MapSet.new(), do: id(artifact, o)
    rejects = for {object, v} <- found, into: %{}, do: {id(artifact, object), v.rejects}

    links =
      for l <- links, l.from not in left_out do
        if is_map_key(rejects, l.from) and is_map_key(l.attributes, "proceeds"),
          do: %{l | attributes: proceeds(l.attributes, rejects[l.from])},
          else: l
      end

    checking =
      for {object, %{checks: checks}} <- found, {code, sure?} <- checks do
        Aspect.intercepts(id(artifact, code), id(artifact, object),
          phase: "before",
          binding: "annotation",
          heuristic: not sure?
        )
      end

    interceptors = found |> Map.keys() |> Enum.sort() |> Enum.map(&interceptor/1)
    {Aspect.framework_interceptors(artifact, interceptors, java.by_id), links ++ checking}
  end

  defp proceeds(attributes, nil), do: Map.delete(attributes, "proceeds")
  defp proceeds(attributes, rejects), do: Map.put(attributes, "proceeds", to_string(rejects))

  defp id(artifact, {:object, _, _} = object), do: element(artifact, object).id
  defp id(_artifact, %Element{id: id}), do: id
end
