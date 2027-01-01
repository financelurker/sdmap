# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.StereotypesTest do
  use ExUnit.Case, async: true

  alias SdmapJavaFlow.{Classes, Stereotypes}
  alias SdmapSdk.Element

  @tx "org.springframework.transaction.annotation.Transactional"
  @after_commit "org.springframework.transaction.event.TransactionalEventListener"
  @event_listener "org.springframework.context.event.EventListener"
  @module "org.springframework.modulith.events.ApplicationModuleListener"

  # An annotation class with these annotations, and its attributes with what they are an alias of.
  defp annotation(name, annotations, aliases) do
    class =
      Element.new("unit", "a", name,
        attributes: %{"kind" => "annotation", "annotations" => annotations}
      )

    attributes =
      for {attribute, type, target} <- aliases do
        to = %{"annotation" => %{"class" => type}, "attribute" => target}
        alias_for = used("org.springframework.core.annotation.AliasFor", to)

        Element.new("function", "a", "#{name}##{attribute}()Ljava/lang/Object;",
          parent: class.id,
          attributes: %{"annotations" => [alias_for]}
        )
      end

    {class, attributes}
  end

  defp java(annotations) do
    {classes, attributes} = Enum.unzip(annotations)
    Classes.index(classes, List.flatten(attributes))
  end

  defp used(type, values \\ %{}), do: %{"type" => type, "values" => values}
  defp constant(name), do: %{"constant" => name}

  defp values(java, annotations, type),
    do: java |> Stereotypes.find(annotations, type) |> Enum.map(& &1["values"])

  test "the listener of Spring Modulith is all that it is composed of" do
    java = java([])

    assert [%{"propagation" => %{"constant" => "REQUIRES_NEW"}}] =
             values(java, [used(@module)], @tx)

    assert values(java, [used(@module)], @after_commit) == [%{}]

    assert Stereotypes.has?(
             java,
             [used(@module)],
             "org.springframework.scheduling.annotation.Async"
           )

    set = %{
      "propagation" => constant("NOT_SUPPORTED"),
      "readOnlyTransaction" => true,
      "condition" => "#a"
    }

    assert values(java, [used(@module, set)], @tx) ==
             [%{"propagation" => constant("NOT_SUPPORTED"), "readOnly" => true}]

    assert values(java, [used(@module, set)], @event_listener) == [%{"condition" => "#a"}]
  end

  test "an annotation of the application's own hands on what is set on it, the outermost wins" do
    inner =
      annotation("Inner", [used(@tx, %{"timeout" => 5})], [
        {"how", @tx, "propagation"},
        {"only", @tx, "readOnly"}
      ])

    outer =
      annotation("Outer", [used("Inner", %{"how" => constant("NEVER"), "only" => true})], [
        {"mode", @tx, "propagation"},
        {"inner", "Inner", "only"}
      ])

    java = java([inner, outer])
    find = &values(java, [used("Outer", &1)], @tx)

    assert find.(%{}) ==
             [%{"timeout" => 5, "propagation" => constant("NEVER"), "readOnly" => true}]

    assert find.(%{"mode" => constant("MANDATORY"), "inner" => false}) ==
             [%{"timeout" => 5, "propagation" => constant("MANDATORY"), "readOnly" => false}]
  end

  test "an annotation that the map does not know may stand for more" do
    own = annotation("Own", [used("com.acme.Work"), used("Own")], [])
    plain = annotation("Plain", [used(@tx), used("Plain")], [])
    java = java([own, plain])

    assert Stereotypes.unresolved?(java, [used("com.acme.Work")])
    assert Stereotypes.unresolved?(java, [used(@tx), used("Own")])
    refute Stereotypes.unresolved?(java, [used(@tx), used(@module), used("Plain")])
    refute Stereotypes.unresolved?(java, [])
  end
end
