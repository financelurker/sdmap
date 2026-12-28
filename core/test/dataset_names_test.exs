# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCore.DatasetNamesTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapCore.DatasetNames
  alias SdmapSdk.Element
  alias SdmapSpec.Contract

  defp table(address, name, namespace \\ "shop", technology \\ "sql") do
    Element.new("dataset", "app", Contract.key(technology, namespace, address),
      name: name,
      attributes: %{
        "contract" => Contract.attribute("data", technology, namespace, address),
        "shape" => "table"
      }
    )
  end

  defp names(elements), do: elements |> DatasetNames.qualify() |> Enum.map(& &1.name)

  test "tables of the same name have their schema in front, others keep their name" do
    assert names([
             table("invoice", "invoice"),
             table("archive.invoice", "Invoice"),
             table("live.invoice", "invoice"),
             table("live.orders", "orders")
           ]) == ["invoice", "archive.Invoice", "live.invoice", "orders"]
  end

  test "the same table in two applications and one of another technology are not told apart" do
    elements = [
      table("live.invoice", "invoice"),
      table("live.invoice", "invoice", "billing"),
      table("archive.invoice", "invoice", "shop", "other")
    ]

    assert DatasetNames.qualify(elements) == elements
  end

  test "only the name of a table changes" do
    file = Element.new("dataset", "app", "file shop invoice", name: "invoice")
    tables = [table("a.invoice", "invoice"), table("b.invoice", "invoice")]

    assert [^file, a, b] = DatasetNames.qualify([file | tables])
    assert [%{a | name: "invoice"}, %{b | name: "invoice"}] == tables
  end

  property "the order of the elements does not matter" do
    tables = for s <- ~w(a. b. c.d. ) ++ [""], n <- ~w(x y), do: table(s <> n, n)
    expected = tables |> DatasetNames.qualify() |> Enum.sort()

    check all(shuffled <- StreamData.map(StreamData.integer(), fn _ -> Enum.shuffle(tables) end)) do
      assert shuffled |> DatasetNames.qualify() |> Enum.sort() == expected
    end
  end

  test "the work grows with the number of tables" do
    calls = fn n ->
      tables = for i <- 1..n, do: table("s#{i}.t", "t")

      SdmapTest.CallCount.total([DatasetNames, Enum, String], fn ->
        DatasetNames.qualify(tables)
      end)
    end

    assert calls.(400) <= 2.2 * calls.(200)
  end
end
