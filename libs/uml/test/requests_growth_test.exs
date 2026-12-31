# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapUml.RequestsGrowthTest do
  use ExUnit.Case, async: false

  alias SdmapReach.Order
  alias SdmapSdk.{ControlFlow, Element, Link}
  alias SdmapUml.Requests

  # A method with `n` steps that write to a table each.
  defp count(n) do
    tables = for i <- 1..n, do: Element.new("dataset", "s", "sql t#{i}", name: "t#{i}")

    nodes =
      for i <- 1..n, do: %{"kind" => "call", "method" => "org.lib.Jdbc#update()V", "line" => i}

    edges = for i <- 1..(n - 1), do: %{"from" => i - 1, "to" => i}

    method =
      Element.new("function", "s", "app.Pay#pay()V",
        name: "pay()",
        attributes: %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}
      )

    links =
      for {t, i} <- Enum.with_index(tables),
          do: Link.new("writes", method.id, t.id, %{"nodes" => [i]})

    index = Requests.index([method | tables], links)

    SdmapTest.CallCount.total([Requests, Order, ControlFlow], fn ->
      Requests.place(method, index)
    end)
  end

  test "placing what a method writes takes time that grows with its steps" do
    [some, twice] = [count(400), count(800)]
    assert twice <= 2.1 * some, "#{some} and #{twice}"
  end
end
