# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.TogetherTest do
  # Not async: call counts would include calls that other tests make.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.Together
  alias SdmapReach.CalleesFirst
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  # The groups of the artifacts, each `{source, layout}`, that have one class each.
  defp groups(artifacts, bundled, linked \\ []) do
    layouts = for {source, layout} <- artifacts, do: artifact(source, layout)
    classes = for {source, _} <- artifacts, into: %{}, do: {source, class(source)}
    links = for {a, b} <- linked, do: Link.new("calls", classes[a].id, classes[b].id)
    Together.groups(layouts, bundled, layouts ++ Map.values(classes), links)
  end

  defp artifact(source, layout),
    do: Element.new("artifact", source, "artifact", attributes: %{"layout" => layout})

  defp class(source), do: Element.new("unit", source, "p.A")

  test "an application is together with what it bundles, also over a shared JAR" do
    apps = [{"shop", "spring-boot"}, {"billing", "war"}, {"stock", "spring-boot"}]
    jars = [{"core", "plain"}, {"shared", "plain"}]
    bundled = [{"core", "shop"}, {"shared", "shop"}, {"shared", "billing"}]
    expected = [["billing", "core", "shared", "shop"], ["stock"]]

    assert groups(apps ++ jars, bundled) == expected
    assert groups(Enum.reverse(jars ++ apps), Enum.reverse(bundled)) == expected
    assert groups([], []) == []
  end

  test "applications are together if a link leads from one to the other" do
    apps = for source <- ~w(a b c), do: {source, "spring-boot"}
    assert groups(apps, []) == [["a"], ["b"], ["c"]]
    assert groups(apps, [], [{"c", "a"}, {"b", "b"}]) == [["a", "c"], ["b"]]
  end

  test "a JAR that nothing bundles may run with each of the others" do
    apps = [{"a", "spring-boot"}, {"b", "spring-boot"}, {"tool", "plain"}]
    assert groups(apps, []) == [["a", "b", "tool"]]
  end

  test "takes time by the number of the applications" do
    calls = fn n ->
      apps = for i <- 1..n, do: {"app#{i}", "spring-boot"}
      jars = for i <- 1..n, do: {"jar#{i}", "plain"}
      bundled = for i <- 1..n, do: {"jar#{i}", "app#{i}"}

      CallCount.total([Together, CalleesFirst, Enum, Map, MapSet, :lists], fn ->
        assert length(groups(apps ++ jars, bundled)) == n
      end)
    end

    assert calls.(400) / calls.(200) < 2.2
  end
end
