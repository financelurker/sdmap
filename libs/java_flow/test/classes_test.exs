# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.ClassesTest do
  use ExUnit.Case, async: true

  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  defp class(name, super, access \\ [], kind \\ "class") do
    Element.new("unit", "a", name,
      attributes: %{"super" => super, "access" => access, "kind" => kind}
    )
  end

  defp method(class, access \\ []) do
    Element.new("function", "a", "#{class.key}#go()V",
      parent: class.id,
      attributes: %{"access" => access}
    )
  end

  setup do
    port = class("Port", nil, ["abstract"], "interface")
    base = class("Base", nil, ["abstract"])
    order = class("Order", "Base")
    paid = class("Paid", "Order")
    open = class("Open", "Base")
    methods = [method(port, ["abstract"]), method(base, ["abstract"]), method(order)]
    %{java: Classes.index([port, base, order, paid, open], methods)}
  end

  test "the concrete classes by themselves and their super classes", %{java: java} do
    assert Classes.concrete(java) == %{
             "Base" => ~w(Open Order Paid),
             "Order" => ~w(Order Paid),
             "Paid" => ["Paid"],
             "Open" => ["Open"]
           }
  end

  test "a method overrides those of the same signature further up", %{java: java} do
    order = java.types["Order"]
    assert Classes.declared(java, order, "go()V").key == "Order#go()V"
    assert Classes.declared(java, order, "stop()V") == nil
    assert Classes.declared(java, java.types["Paid"], "go()V") == nil
    assert [%{key: "Base#go()V"}] = Classes.overridden(java, method(order))
    assert Classes.overridden(java, method(java.types["Base"])) == []
  end

  test "an object runs the nearest method with code in the map", %{java: java} do
    assert Classes.runs(java, "Paid", "go()V").key == "Order#go()V"
    assert Classes.runs(java, "Open", "go()V") == nil
    assert Classes.runs(java, "Port", "go()V") == nil
    assert Classes.runs(java, "Unknown", "go()V") == nil

    # What a class inherits from a library.
    paid = class("Paid", "lib.Order")
    method = method(paid)
    inherited = %{method | attributes: %{"inherited" => ["lib.Order"]}}
    assert [paid] |> Classes.index([method]) |> Classes.runs("Paid", "go()V") == method
    assert [paid] |> Classes.index([inherited]) |> Classes.runs("Paid", "go()V") == nil
  end

  test "a call tells where its object comes from" do
    field = %{"field" => "port", "of" => %{"this" => true}}

    nodes = {
      Map.put(field, "kind", "read"),
      %{"kind" => "create", "class" => "Paid"},
      %{"kind" => "call"}
    }

    on = &Classes.called_on(%{"on" => &1}, nodes)
    assert on.(%{"this" => true}) == :this
    assert on.(field) == {:field, "port"}
    assert on.(%{"node" => 0}) == {:field, "port"}
    assert on.(%{"node" => 1}) == {:created, "Paid"}
    assert on.(%{"node" => 2}) == nil
    assert on.(%{"parameter" => 0}) == nil
    assert Classes.called_on(nil, {}) == nil
  end

  test "the objects are known if all have the method", %{java: java} do
    fields = %{
      {"Use", "all"} => {["Order", "Paid"], true},
      {"Use", "open"} => {["Order", "Open"], true},
      {"Use", "some"} => {["Order"], false}
    }

    objects = &Classes.objects(java, "Use", &1, "go()V", fields)
    assert objects.({:created, "Paid"}) == {["Paid"], true}
    assert objects.({:field, "all"}) == {["Order", "Paid"], true}
    assert objects.({:field, "open"}) == {["Order", "Open"], false}
    assert objects.({:field, "some"}) == {["Order"], false}
    assert objects.({:field, "other"}) == nil
    assert objects.(:this) == nil
  end
end
