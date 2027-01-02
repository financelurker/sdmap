# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.SignatureTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapUml.Signature

  doctest Signature

  defp method(key, name, attributes),
    do: %Element{
      id: key,
      type: "function",
      key: key,
      name: name,
      source: "s",
      attributes: attributes
    }

  test "shows parameter names, generic types and the result" do
    m =
      method("a.S#save(Ljava/util/List;I)V", "save(List, int)", %{
        "parameters" => ["java.util.List", "int"],
        "generic_parameters" => ["java.util.List<a.Pet>", "int"],
        "parameter_names" => ["pets", "limit"],
        "returns" => "void"
      })

    assert Signature.label(m) == "save(pets: List<Pet>, limit: int)"
  end

  test "shows only types without parameter names" do
    m =
      method("a.S#find(J)La/Owner;", "find(long)", %{
        "parameters" => ["long"],
        "returns" => "a.Owner"
      })

    assert Signature.label(m) == "find(long): Owner"
  end

  test "ignores names and generic types whose count does not match" do
    m =
      method("a.S#find(JJ)La/Owner;", "find(long, long)", %{
        "parameters" => ["long", "long"],
        "parameter_names" => ["a"],
        "generic_parameters" => ["long"],
        "returns" => "a.Owner"
      })

    assert Signature.label(m) == "find(long, long): Owner"
  end

  test "a constructor and a static initializer show no result" do
    init =
      method("a.Owner#<init>(J)V", "Owner(long)", %{
        "kind" => "constructor",
        "parameters" => ["long"],
        "parameter_names" => ["id"],
        "returns" => "void"
      })

    clinit = method("a.Owner#<clinit>()V", "static initializer", %{"returns" => "void"})

    assert Signature.label(init) == "Owner(id: long)"
    assert Signature.label(clinit) == "static initializer"
  end

  test "a function that is known by its arity shows its parameters if it has any" do
    place = fn attributes ->
      method("Shop#place/2", "place/2", Map.merge(%{"name" => "place", "arity" => 2}, attributes))
    end

    typed = %{
      "parameter_names" => ["order", "_"],
      "parameters" => ["Shop.Order.t()", "keyword()"],
      "returns" => "{:ok, Shop.Order.t()} | :error"
    }

    assert Signature.label(place.(%{})) == "place/2"
    assert Signature.label(place.(%{"parameter_names" => ["order", "_"]})) == "place(order, _)"

    assert Signature.label(place.(typed)) ==
             "place(order: Order.t(), keyword()): {:ok, Order.t()} | :error"

    assert Signature.name(place.(typed)) == "place"
    assert Signature.typed(typed) == [{"order", "Shop.Order.t()"}, {"_", "keyword()"}]
    refute Signature.by_arity?(%{"parameter_names" => ["order"], "name" => "place"})
  end

  test "any other element keeps its name" do
    e = %Element{id: "c", type: "unit", key: "a.B", name: "B", source: "s"}
    assert Signature.label(e) == "B"
  end
end
