# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.LifecycleEventsTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSdk.Element
  alias SdmapSpring.{Analyzer, Events, Java}

  @p "io.sdmap.purchases."
  @r "org.springframework.data.relational.core.mapping.event."
  @listener %{"type" => "org.springframework.context.event.EventListener", "values" => %{}}
  @order "L#{String.replace(@p, ".", "/")}Order;"

  defp class(name, attributes \\ %{}) do
    defaults = %{"kind" => "class", "access" => [], "annotations" => [], "interfaces" => []}
    Element.new("unit", "app", @p <> name, attributes: Map.merge(defaults, attributes))
  end

  defp method(owner, signature, attributes \\ %{}) do
    defaults = %{"kind" => "method", "access" => [], "annotations" => []}

    Element.new("function", "app", owner.key <> "#" <> signature,
      parent: owner.id,
      attributes: Map.merge(defaults, attributes)
    )
  end

  # A method that takes a lifecycle event, of an aggregate or of any (`?`).
  defp taking(owner, name, event, aggregate, attributes \\ %{}) do
    generic = if aggregate, do: "#{@r}#{event}<#{aggregate}>"
    signature = "#{name}(L#{String.replace(@r <> event, ".", "/")};)V"
    method(owner, signature, Map.put(attributes, "generic_parameters", List.wrap(generic)))
  end

  defp short(text), do: text |> String.replace(@r, "") |> String.replace(@p, "")

  # The listeners as {class#method, event, heuristic}, without the packages.
  defp listeners(elements) do
    artifact = Element.new("artifact", "app", "app")
    java = Java.of(Java.base([artifact | elements]), artifact)

    for l <- Events.listeners(java, Java.classes(java)) do
      {l.method.key |> short() |> String.split("(") |> hd(), short(l.event), l.heuristic}
    end
  end

  test "a listener of a lifecycle event listens to the event of its aggregate" do
    audit = class("Audit")
    all = class("All", %{"interfaces" => ["org.springframework.context.ApplicationListener"]})
    typed = class("Typed", %{"super" => @r <> "AbstractRelationalEventListener"})

    elements = [
      audit,
      taking(audit, "saved", "AfterSaveEvent", @p <> "Order", %{"annotations" => [@listener]}),
      taking(audit, "any", "AfterDeleteEvent", "?", %{"annotations" => [@listener]}),
      taking(audit, "raw", "AfterConvertEvent", nil, %{"annotations" => [@listener]}),
      all,
      taking(all, "onApplicationEvent", "BeforeSaveEvent", @p <> "Order"),
      typed,
      taking(typed, "onAfterSave", "AfterSaveEvent", @p <> "Order", %{"access" => ["protected"]}),
      taking(typed, "after", "AfterSaveEvent", @p <> "Order"),
      method(typed, "onText(Ljava/lang/String;)V")
    ]

    assert listeners(elements) == [
             {"Audit#raw", "AfterConvertEvent", false},
             {"Audit#any", "AfterDeleteEvent", false},
             {"Audit#saved", "AfterSaveEvent<Order>", false},
             {"Typed#onAfterSave", "AfterSaveEvent<Order>", false},
             {"All#onApplicationEvent", "BeforeSaveEvent<Order>", false}
           ]
  end

  test "an entity callback hears the event of its name, when deleting not for sure" do
    callbacks =
      class("Callbacks", %{
        "interfaces" => [@r <> "AfterSaveCallback", @r <> "BeforeDeleteCallback"]
      })

    change = "Lorg/springframework/data/relational/core/conversion/MutableAggregateChange;"
    object = "Ljava/lang/Object;"

    elements = [
      callbacks,
      method(callbacks, "onAfterSave(#{@order})#{@order}", %{"access" => ["public"]}),
      method(callbacks, "onAfterSave(#{object})#{object}", %{"access" => ["bridge", "public"]}),
      method(callbacks, "onBeforeDelete(#{@order}#{change})#{@order}"),
      method(callbacks, "onAfterDelete(#{@order})#{@order}")
    ]

    assert listeners(elements) == [
             {"Callbacks#onAfterSave", "AfterSaveEvent<Order>", false},
             {"Callbacks#onBeforeDelete", "BeforeDeleteEvent<Order>", true}
           ]

    # What a callback returns is the aggregate, not an event it publishes.
    artifact = Element.new("artifact", "app", "app")
    java = Java.of(Java.base([artifact | elements]), artifact)
    read = fn _class -> {:error, :enoent} end
    assert Events.publishers(java, Java.classes(java), read, %{}) == {[], []}
  end

  describe "in the application" do
    # The links to the event channels as {from, type, event}, and the
    # attributes of those that have any.
    defp events(extra) do
      elements = jdbc_app_elements() ++ extra
      {:ok, contribution} = Analyzer.analyze(jdbc_app(elements))
      names = Map.new(elements ++ contribution.elements, &{&1.id, &1})

      for l <- contribution.links, l.type in ["listens", "publishes"] do
        from = names[l.from].key |> short() |> String.split("(") |> hd()
        {from, l.type, names[l.to].attributes["spring_event"]["class"] |> short(), l.attributes}
      end
      |> Enum.sort()
    end

    test "a repository method publishes what a listener of its aggregate hears" do
      audit = class("Audit")
      callback = class("Callback", %{"interfaces" => [@r <> "BeforeDeleteCallback"]})

      library =
        Element.new("library", "app", "BOOT-INF/lib/spring-data-jdbc-4.jar",
          attributes: %{"artifact" => "spring-data-jdbc"}
        )

      extra = [
        library,
        audit,
        taking(audit, "saved", "AfterSaveEvent", @p <> "Order", %{"annotations" => [@listener]}),
        taking(audit, "read", "AfterConvertEvent", "?", %{"annotations" => [@listener]}),
        callback,
        method(callback, "onBeforeDelete(#{@order}Ljava/lang/Object;)#{@order}")
      ]

      sync = %{"synchronous" => true}

      assert events(extra) == [
               {"Audit#read", "listens", "AfterConvertEvent", sync},
               {"Audit#read", "listens", "AfterConvertEvent<Category>", sync},
               {"Audit#read", "listens", "AfterConvertEvent<Order>", sync},
               {"Audit#saved", "listens", "AfterSaveEvent<Order>", sync},
               {"Callback#onBeforeDelete", "listens", "BeforeDeleteEvent<Order>",
                Map.put(sync, "heuristic", true)},
               {"CategoryRepository#findByIdGreaterThan", "publishes",
                "AfterConvertEvent<Category>", %{}},
               {"OrderRepository#above", "publishes", "AfterConvertEvent<Order>", %{}},
               {"OrderRepository#deleteById", "publishes", "BeforeDeleteEvent<Order>", %{}},
               {"OrderRepository#findByNumber", "publishes", "AfterConvertEvent<Order>", %{}},
               {"OrderRepository#findNumbersByStatus", "publishes", "AfterConvertEvent<Order>",
                %{}},
               {"OrderRepository#save", "publishes", "AfterSaveEvent<Order>", %{}}
             ]
    end

    test "a channel is named after the event and its aggregate, without their packages" do
      audit = class("Audit")

      saved =
        taking(audit, "saved", "AfterSaveEvent", @p <> "Order", %{"annotations" => [@listener]})

      {:ok, c} = Analyzer.analyze(jdbc_app(jdbc_app_elements() ++ [audit, saved]))
      event = "#{@r}AfterSaveEvent<#{@p}Order>"

      assert [%{name: "AfterSaveEvent<Order>", key: key}] =
               Enum.filter(c.elements, &(&1.attributes["spring_event"]["class"] == event))

      assert String.ends_with?(key, event)
    end

    test "without a listener of a lifecycle event there is no channel" do
      audit = class("Audit")
      placed = method(audit, "on(#{@order})V", %{"annotations" => [@listener]})

      assert events([]) == []

      assert events([audit, placed]) == [
               {"Audit#on", "listens", "Order", %{"synchronous" => true}}
             ]
    end
  end
end
