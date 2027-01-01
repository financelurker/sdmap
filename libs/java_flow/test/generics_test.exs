# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.GenericsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaFlow.{Classes, Generics}
  alias SdmapSdk.Element

  defp class(name, attributes),
    do: Element.new("unit", "a", "p." <> name, attributes: Map.put(attributes, "kind", "class"))

  defp java do
    Classes.index(
      [
        class("Box", %{"super" => "java.lang.Object", "type_parameters" => ["T"]}),
        class("Pair", %{
          "super" => "p.Box",
          "generic_super" => "p.Box<B>",
          "generic_interfaces" => ["java.util.function.Supplier<A>"],
          "type_parameters" => ["A", "B"]
        }),
        class("Orders", %{"super" => "p.Pair", "generic_super" => "p.Pair<p.Order, p.Special>"}),
        class("Bare", %{"super" => "p.Box"}),
        class("Order", %{"super" => "java.lang.Object"}),
        class("Special", %{"super" => "p.Order"})
      ],
      []
    )
  end

  test "a class gives type arguments to the types above it" do
    order = {"p.Order", ["p.Order", "java.lang.Object"]}
    special = {"p.Special", ["p.Special", "p.Order", "java.lang.Object"]}

    above = Generics.above(java(), "p.Orders")
    assert above["p.Pair"] == [order, special]
    assert above["p.Box"] == [special]
    assert above["java.util.function.Supplier"] == [order]
    assert above["p.Orders"] == []

    # An object of the class itself has forgotten them, unless the type says them.
    assert Generics.above(java(), "p.Pair")["p.Box"] == [nil]
    assert Generics.above(java(), "p.Pair<p.Order, p.Special>")["p.Box"] == [special]
    assert Generics.above(java(), "p.Bare")["p.Box"] == [nil]
  end

  test "a type argument fits the same one, and a wildcard within its bound" do
    [special] = Generics.above(java(), "p.Orders")["p.Box"]
    [text] = Generics.above(java(), "p.Box<java.lang.String>")["p.Box"]
    [list] = Generics.above(java(), "p.Box<java.util.List<p.Order>>")["p.Box"]

    for {wanted, given, holds} <- [
          {"p.Special", special, :sure},
          {"p.Order", special, :never},
          {"?", special, :sure},
          {"T", special, :sure},
          {"? extends p.Order", special, :sure},
          {"? extends p.Bare", special, :never},
          {"? super p.Special", special, :sure},
          {"? super p.Orders", special, :possible},
          {"? extends java.lang.CharSequence", text, :sure},
          {"? extends java.lang.Number", text, :never},
          {"java.util.List", list, :sure},
          {"java.util.List<?>", list, :sure},
          {"java.util.List<p.Order>", list, :sure},
          {"java.util.List<p.Special>", list, :never},
          {"p.Order", nil, :possible},
          {"?", nil, :sure},
          {"p.Order", Generics.object(), :never},
          {"java.lang.Object", Generics.object(), :sure}
        ],
        do: assert({wanted, Generics.fits(wanted, given)} == {wanted, holds})

    assert Generics.all_fit(["?", "p.Order"], [special, nil]) == :possible
    assert Generics.all_fit(["p.Order", "?"], [special, nil]) == :never
  end
end
