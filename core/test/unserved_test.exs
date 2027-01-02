# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.UnservedTest do
  use ExUnit.Case, async: false

  Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

  alias SdmapCore.Query
  alias SdmapCore.Query.Index
  alias SdmapSdk.{Element, Link}

  defp channel(address) do
    contract = SdmapSpec.Contract.attribute("message", "kafka", "ns", address)
    key = SdmapSpec.Contract.key("kafka", "ns", address)
    Element.new("channel", "app", key, name: address, attributes: %{"contract" => contract})
  end

  defp map(n) do
    channels = for i <- 1..n, do: channel("orders.#{i}")
    code = Element.new("function", "app", "a.Listener#on()V")
    heard = for c <- Enum.take_every(channels, 2), do: Link.new("listens", code.id, c.id)
    {channels, [code | channels], heard}
  end

  test "contracts that no code of the map receives, the same from a list and an index" do
    {channels, elements, links} = map(4)
    [_, second, _, fourth] = channels
    none = %{second.id => false, fourth.id => false}
    assert Query.unserved(elements, links, channels) == none
    assert Query.unserved(Index.new(elements, links), [], channels) == none

    half = Element.new("artifact", "app", "artifact", attributes: %{"unread" => "incomplete"})
    assert Query.unserved([half | elements], links, [second]) == %{second.id => true}
    assert Query.unserved(elements, links, []) == %{}
  end

  test "the calls grow with the contracts" do
    count = fn n ->
      {channels, elements, links} = map(n)
      index = Index.new(elements, links)

      SdmapTest.CallCount.total([SdmapReach, SdmapCore.Query, SdmapCore.Query.Index], fn ->
        Query.unserved(index, [], channels)
      end)
    end

    {small, large} = {count.(200), count.(400)}
    assert large / small < 2.1, inspect({small, large})
  end
end
