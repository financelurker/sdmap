# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ApplicationsTest do
  # Not async: call counts would include calls that other tests make.
  use ExUnit.Case, async: false

  alias SdmapJavaFlow.Together
  alias SdmapSdk.Analyzer.{Input, SnapshotSource}
  alias SdmapSdk.Element
  alias SdmapSpring.{Analyzer, Events, Java}
  alias SdmapTest.CallCount

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @listener "org.springframework.context.event.EventListener"
  @bean "org.springframework.context.annotation.Bean"
  @set "org.springframework.context.event.SimpleApplicationEventMulticaster#setTaskExecutor("
  @executor "org.springframework.core.task.SimpleAsyncTaskExecutor"

  # A map of `applications`, each `{source, revision, whether listeners run aside}`.
  defp input(applications) do
    {:ok, {_, jar}} = :zip.create(~c"app.jar", [{~c"BOOT-INF/classes/a.txt", "a"}], [:memory])

    sources =
      for {id, revision, _} <- applications do
        item = %{key: "artifact", revision: revision, sha256: String.duplicate(revision, 64)}
        %SnapshotSource{id: id, type: "jar", mode: "frozen", items: [item]}
      end

    %Input{
      sources: sources,
      read: fn _source, "artifact" -> {:ok, jar} end,
      elements: Enum.flat_map(applications, &elements/1),
      links: [],
      options: %{}
    }
  end

  defp elements({id, _revision, aside?}) do
    app =
      Element.new("artifact", id, "artifact", name: id, attributes: %{"layout" => "spring-boot"})

    class = %{"kind" => "class", "access" => [], "annotations" => [], "interfaces" => []}
    shop = Element.new("unit", id, "p.Shop", parent: app.id, attributes: class)

    method = fn key, annotation, nodes ->
      Element.new("function", id, "p.Shop#" <> key,
        parent: shop.id,
        attributes: %{
          "kind" => "method",
          "params" => [],
          "returns" => "org.springframework.context.event.ApplicationEventMulticaster",
          "access" => [],
          "annotations" => [%{"type" => annotation, "values" => %{}}],
          "control_flow" => %{"nodes" => nodes}
        }
      )
    end

    nodes = [
      %{"kind" => "create", "class" => @executor},
      %{"kind" => "call", "method" => @set <> "L;)V", "from" => [%{"node" => 0}]}
    ]

    multicaster = method.("applicationEventMulticaster()V", @bean, nodes)

    [app, shop, method.("on(Lp/Placed;)V", @listener, [])] ++
      if(aside?, do: [multicaster], else: [])
  end

  # Whether the listener of each application runs in the thread of the publisher.
  defp synchronous(input) do
    {:ok, contribution} = Analyzer.analyze(input)
    source = Map.new(input.elements, &{&1.id, &1.source})

    for %{type: "listens"} = l <- contribution.links,
        into: %{},
        do: {source[l.from], l.attributes["synchronous"]}
  end

  test "what one application sets up does not count for another" do
    assert synchronous(input([{"a", "1", true}, {"b", "1", false}])) ==
             %{"a" => false, "b" => true}
  end

  test "only the application that has changed is analyzed again" do
    {:ok, kept} = Agent.start_link(fn -> %{} end)

    # Keeps each result as the cache does, in the external term format.
    keep = fn key, make ->
      key = :erlang.term_to_binary(key, [:deterministic])

      bytes =
        Agent.get(kept, & &1[key]) ||
          tap(
            :erlang.term_to_binary(make.()),
            &Agent.update(kept, fn k -> Map.put(k, key, &1) end)
          )

      :erlang.binary_to_term(bytes, [:safe])
    end

    one = [{"a", "1", true}, {"b", "1", false}]
    two = [{"a", "1", true}, {"b", "2", true}]

    for {applications, results} <- [{one, 2}, {one, 2}, {two, 3}] do
      input = input(applications)
      assert Analyzer.analyze(%{input | keep: keep}) == Analyzer.analyze(input)
      assert Agent.get(kept, &map_size/1) == results
    end

    # What another source has that the analyzer does not read changes nothing.
    input = input(two)
    page = Element.new("document", "docs", "page")
    Analyzer.analyze(%{input | keep: keep, elements: [page | input.elements]})
    assert Agent.get(kept, &map_size/1) == 3
  end

  test "analyzing applications takes time by their number" do
    calls = fn n ->
      input = input(for i <- 1..n, do: {"app#{i}", "1", false})

      CallCount.total([Analyzer, Java, Events, Together], fn ->
        assert map_size(synchronous(input)) == n
      end)
    end

    assert calls.(16) / calls.(8) < 2.2
  end
end
