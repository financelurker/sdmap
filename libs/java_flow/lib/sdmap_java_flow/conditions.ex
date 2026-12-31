# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Conditions do
  @moduledoc """
  What a bean depends on at run time: `@Profile`, `@Conditional` and the
  annotations of Spring named `Conditional…` (such as
  `@ConditionalOnProperty`), on a class or a `@Bean` method, also through
  annotations of the application that carry one.

  The map does not know the profiles and settings of a deployment, so
  none is evaluated: what depends on one is possible. So is a class of a bundled
  JAR that the application does not find (`absent` of `t:SdmapJavaFlow.Injection.java/0`).
  """

  alias SdmapJavaFlow.{Classes, Injection}
  alias SdmapSdk.Element

  @profile "org.springframework.context.annotation.Profile"
  @spring "org.springframework."

  @typedoc "The conditions of a declaration, sorted: all of them must hold."
  @type t :: [map()]

  @doc "The conditions that an element's own annotations name, and whether it is found at all."
  @spec of(Injection.java(), Element.t()) :: t()
  def of(java, element) do
    absent = if element.key in java.absent, do: [%{"absent" => element.key}], else: []
    (absent ++ named(java, Classes.annotations(element), [])) |> Enum.uniq() |> Enum.sort()
  end

  @doc "The conditions of the bean of a `@Bean` method of `class`: its own and those of the class."
  @spec of_bean(Injection.java(), Element.t(), Element.t()) :: t()
  def of_bean(java, class, method),
    do: (of(java, class) ++ of(java, method)) |> Enum.uniq() |> Enum.sort()

  @doc "Whether something with these conditions is absent wherever something with `others` is."
  @spec implied?(t(), t()) :: boolean()
  def implied?(conditions, others), do: others -- conditions == []

  defp named(java, annotations, seen) do
    Enum.flat_map(annotations, fn %{"type" => type} = a ->
      cond do
        condition?(type) -> [a]
        type in seen -> []
        class = java.types[type] -> named(java, Classes.annotations(class), [type | seen])
        true -> []
      end
    end)
  end

  defp condition?(@profile), do: true

  defp condition?(@spring <> _ = type),
    do: type |> String.split(".") |> List.last() |> String.starts_with?("Conditional")

  defp condition?(_type), do: false
end
