# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapUml.LeavesGrowthTest do
  use ExUnit.Case, async: false

  alias SdmapSdk.{Element, Link}

  defp element(type, key, more),
    do: Element.new(type, "s", key, Keyword.put_new(more, :name, key))

  defp contract(address) do
    element("operation", SdmapSpec.Contract.key("http", "ns", address),
      name: address,
      attributes: %{"contract" => SdmapSpec.Contract.attribute("call", "http", "ns", address)}
    )
  end

  # `n` flows: an entry calls a method that requests an operation of the
  # map, whose handler requests one that leaves it.
  defp flows(n) do
    class = element("unit", "C", attributes: %{"kind" => "class"})

    parts =
      for i <- 1..n do
        [entry, step, handler] =
          for m <- ~w(e s h), do: element("function", "C##{m}#{i}()", parent: class.id)

        [served, inner, far] = for c <- ~w(in mid far), do: contract("GET /#{c}/#{i}")

        {[entry, step, handler, served, inner, far],
         [
           Link.new("exposes", entry.id, served.id),
           Link.new("calls", entry.id, step.id, %{"order" => 0}),
           Link.new("requests", step.id, inner.id),
           Link.new("exposes", handler.id, inner.id),
           Link.new("requests", handler.id, far.id)
         ]}
      end

    {[class | Enum.flat_map(parts, &elem(&1, 0))], Enum.flat_map(parts, &elem(&1, 1))}
  end

  test "the leaves of the sequences grow with the flows" do
    count = fn n ->
      {elements, links} = flows(n)
      run = fn -> SdmapUml.sequences(elements, links, 1) end
      leaves = run.() |> Enum.filter(&String.contains?(&1.entry.name, "GET /in/"))
      assert Enum.map(leaves, &length(&1.leaves)) == List.duplicate(2, n)
      SdmapTest.CallCount.total([SdmapUml, SdmapUml.Effects, SdmapReach.Effects], run)
    end

    [once, twice] = for n <- [100, 200], do: count.(n)
    assert twice / once < 2.2
  end
end
