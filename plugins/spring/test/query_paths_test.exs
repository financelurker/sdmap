# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.QueryPathsTest do
  # Counts function calls, which it traces for the whole virtual machine.
  use ExUnit.Case, async: false

  import SdmapSpring.TestHelper

  alias SdmapSdk.Element
  alias SdmapSpring.{Analyzer, Java, Joins}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @lines "io.sdmap.cb.OrderLine"
  @orders "io.sdmap.cb.Order"

  # What the methods of a class read through associations. What loading the lines reads
  # after them, since they load their order eagerly, is only possible.
  defp reads(input, class) do
    {:ok, contribution} = Analyzer.analyze(input)
    elements = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})

    for %{type: "reads", attributes: %{"via" => via} = a} = link <- contribution.links,
        a["runs"] == nil,
        [^class, method] <- [String.split(elements[link.from].key, "#")],
        %{"path" => path} <- via do
      method = method |> String.split("(") |> hd() |> String.replace(~r/\$\w+\$\d+$/, "")
      {method, elements[link.to].name, path}
    end
    |> Enum.sort()
  end

  defp with_version(input, version) do
    library =
      Element.new("library", "app", "spring-data-jpa",
        attributes: %{"artifact" => "spring-data-jpa", "version" => version}
      )

    jar = Enum.find(input.elements, &(&1.type == "artifact"))
    %{input | elements: [%{library | parent: jar.id} | input.elements]}
  end

  defp entities do
    elements = callbacks_app().elements
    java = Java.of(Java.base(elements), Enum.find(elements, &(&1.type == "artifact")))
    keys = %{"OrderLine" => @lines, "Order" => @orders, @lines => @lines, @orders => @orders}
    %{java: java, keys: keys, key_of: fn _entity -> ["id"] end}
  end

  test "queries that the code builds read the tables of the associations that they go through" do
    # Not here: `byKey`, for which the table of the lines has the key of the order, and
    # `byName`, whose name is known only when it runs.
    assert reads(callbacks_app(), "io.sdmap.cb.LineSearch") == [
             {"byStatus", "orders", "order"},
             {"lambda$countJoined", "orders", "order"},
             {"lambda$late", "orders", "order"},
             {"orders", "orders", "order"},
             {"priced", "order_lines", "lines"},
             {"sorted", "orders", "order"}
           ]
  end

  test "so do the queries of a repository, by their paths and by an entity graph" do
    found = [{"findByPrice", "orders", "order"}, {"late", "orders", "order"}]
    app = callbacks_app()

    assert app |> with_version("4.0.1") |> reads("io.sdmap.cb.LineRepository") == found

    # Until version 4, Spring Data JPA joins an association also for its key.
    for older <- [app, with_version(app, "3.5.0")] do
      assert reads(older, "io.sdmap.cb.LineRepository") ==
               [{"countByOrderId", "orders", "order"} | found]
    end
  end

  test "what a path ends at" do
    entities = entities()

    # A field that is no collection has no table of one.
    reached = fn text ->
      entities |> Joins.reached(text) |> Enum.reject(&match?({:collection, _, _, _}, &1))
    end

    joined = [{:entity, @orders, {@lines, "order"}}]

    assert reached.("select l from OrderLine l where l.order = ?1 or l.order.id = ?2") == []
    assert reached.("select l.order from OrderLine l") == joined
    assert reached.("select l.order.id from OrderLine l") == []
    assert reached.("delete from OrderLine l where l.order.status = 'late'") == joined
    assert reached.("update OrderLine set price = 1 where order.status = 'late'") == joined

    # The elements of a collection are in its table, or else in their own.
    elements = {:elements, @orders, "lines", @lines, {@orders, "lines"}}
    assert reached.("select o from Order o where size(o.lines) > 1") == [elements]
  end

  test "the effort grows linearly with the paths of a statement" do
    entities = entities()

    calls = fn n ->
      paths = Enum.map_join(1..n, " or ", &"l.order.status = 'late#{&1}'")
      text = "select l from OrderLine l where " <> paths

      SdmapTest.CallCount.total([Joins, SdmapSql.Query, Java], fn ->
        assert [_, _, _] = Joins.reached(entities, text)
      end)
    end

    assert calls.(400) <= 2.1 * calls.(200)
  end
end
