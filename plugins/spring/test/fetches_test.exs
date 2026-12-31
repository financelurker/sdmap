# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.FetchesTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Element
  alias SdmapSpring.{Fetches, Java}

  # Order → customer → region → order (a circle), Order → tags; its lines
  # load late.
  @associations %{
    "Order" => [
      %{"field" => "customer", "target" => "Customer", "fetch" => "EAGER"},
      %{"field" => "lines", "target" => "Line", "cascade" => ["ALL"]},
      %{"field" => "tags", "fetch" => "EAGER"}
    ],
    "Customer" => [%{"field" => "home.region", "target" => "Region", "fetch" => "EAGER"}],
    "Region" => [%{"field" => "latest", "target" => "Order", "fetch" => "EAGER"}],
    "Line" => [%{"field" => "region", "target" => "Region", "fetch" => "EAGER"}]
  }

  @tables %{
    "Order" => ["orders"],
    "Customer" => ["people", "customers"],
    "Region" => ["regions"],
    "Line" => ["lines"]
  }

  @method Element.new("function", "app", "OrderRepository#findById")

  defp java(associations) do
    types =
      Map.new(associations, fn {key, list} ->
        {key, Element.new("unit", "app", key, attributes: %{"jpa" => %{"associations" => list}})}
      end)

    artifact = Element.new("artifact", "app", "app")
    %Java{artifact: artifact, classes: types, types: types, methods_of: %{}, by_id: %{}}
  end

  defp reads(events, attrs \\ %{}, lifecycles \\ %{}) do
    lifecycles = Map.merge(Map.new(@tables, fn {key, _} -> {key, [key]} end), lifecycles)
    attrs = Map.put(attrs, "lifecycle", [%{"entity" => "Order", "events" => events}])
    collections = %{{"Order", "tags"} => ["order_tags"], {"Order", "lines"} => ["order_lines"]}

    {"reads", @method, "orders", attrs}
    |> Fetches.accesses(java(@associations), lifecycles, @tables, collections)
    |> Enum.map(fn {"reads", @method, table, attrs} -> {table, attrs} end)
  end

  defp paths(reads), do: for({table, %{"via" => [via]}} <- reads, do: {table, via["path"]})

  test "loading an entity reads what its eager associations reach, each entity once" do
    assert reads(["load"]) |> paths() |> Enum.sort() == [
             {"customers", "customer"},
             {"order_tags", "tags"},
             {"people", "customer"},
             {"regions", "customer.home.region"}
           ]

    assert {"regions",
            %{
              "via" => [%{"entity" => "Order", "path" => "customer.home.region"}],
              "lifecycle" => [%{"entity" => "Region", "events" => ["load"]}],
              "heuristic" => true,
              "runs" => "possible"
            }} in reads(["load"], %{"heuristic" => true})
  end

  test "only an access by key surely reads them" do
    runs = fn attrs -> for {_, a} <- reads(["load"], attrs), uniq: true, do: a["runs"] end
    assert runs.(%{}) == ["possible"]
    assert runs.(%{"by_key" => true}) == [nil]
    assert runs.(%{"by_key" => true, "runs" => "possible"}) == ["possible"]
  end

  test "merging and removing load what they cascade to, and what loads with that" do
    for events <- [~w(persist update), ["remove"]] do
      assert {"lines", "lines"} in paths(reads(events))
      assert {"order_lines", "lines"} in paths(reads(events))
      assert {"regions", "lines.region"} in paths(reads(events))
      refute Enum.any?(paths(reads(events)), &match?({"order_tags", _}, &1))
      assert Enum.all?(reads(events, %{"by_key" => true}), &(elem(&1, 1)["runs"] == "possible"))
    end
  end

  test "persisting loads nothing, and an access past the life of objects neither" do
    assert reads(["persist"]) == []
    assert reads(["update"]) == []
    access = {"reads", @method, "orders", %{}}
    assert Fetches.accesses(access, java(@associations), %{}, @tables, %{}) == []
  end

  test "an abstract target loads its concrete entities" do
    found = reads(["load"], %{}, %{"Region" => ["Region", "Line"]})
    assert {"lines", "customer.home.region"} in paths(found)
  end
end
