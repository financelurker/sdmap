# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapWebmap.AspectsGrowthTest do
  use ExUnit.Case, async: false

  alias SdmapSdk.{Aspect, Element, Link}

  # A method with `n` steps: at each, one method goes round, one runs before,
  # which writes a table, and one after.
  defp input(n) do
    element = fn type, key, more ->
      Element.new(type, "s", key, [name: key, layers: ["java"]] ++ more)
    end

    artifact = element.("artifact", "app", [])
    package = element.("namespace", "p", parent: artifact.id)
    [work, audit] = for c <- ~w(p.Work p.Audit), do: element.("unit", c, parent: package.id)

    function = fn class, name, more ->
      element.("function", "#{class.key}##{name}()V", [parent: class.id] ++ more)
    end

    [round, before, later] = for m <- ~w(a b c), do: function.(audit, m, [])
    steps = for i <- 1..n, do: function.(work, "step#{i}", [])

    log =
      element.("dataset", "log", attributes: %{"contract" => %{"technology" => "sql"}})

    calls = for s <- steps, do: %{"kind" => "call", "method" => s.key}
    edges = for i <- 0..(n - 1), do: %{"from" => i, "to" => i + 1}
    flow = %{"nodes" => [%{"kind" => "initial"} | calls], "edges" => edges}
    run = function.(work, "run", attributes: %{"control_flow" => flow})

    links =
      for {step, i} <- Enum.with_index(steps, 1),
          link <- [
            Link.new("calls", run.id, step.id, %{"order" => i}),
            Aspect.intercepts(round.id, step.id, phase: "around", mechanism: "weaving"),
            Aspect.intercepts(before.id, step.id, phase: "before", mechanism: "weaving"),
            Aspect.intercepts(later.id, run.id, phase: "after", scope: %{"nodes" => [i]})
          ],
          do: link

    elements = [artifact, package, work, audit, round, before, later, log, run | steps]

    %SdmapSdk.Output.Input{
      name: "Demo",
      sources: [%{id: "s", type: "jar", mode: :pinned, snapshot: String.duplicate("a", 64)}],
      elements: Enum.sort_by(elements, & &1.id),
      links: Enum.sort_by([Link.new("writes", before.id, log.id) | links], &Link.sort_key/1)
    }
  end

  test "the work grows with the steps that something intercepts" do
    modules = [
      SdmapWebmap.Uml,
      SdmapWebmap.Activity,
      SdmapWebmap.Activity.Aspects,
      SdmapUml.Aspects
    ]

    count = fn n ->
      input = input(n)

      SdmapTest.CallCount.total(modules, fn ->
        files = SdmapWebmap.Uml.files(input)
        assert Enum.any?(files, fn {_, content} -> IO.iodata_to_binary(content) =~ "p.Audit" end)
      end)
    end

    [once, twice] = for n <- [50, 100], do: count.(n)
    assert twice / once < 2.2
  end

  test "what diagrams and activities both read of the code is found once" do
    found = [
      {SdmapReach.Effects, :leaving, 3},
      {SdmapReach.Effects, :reached_each, 4},
      {SdmapReach.Effects, :elsewhere, 3},
      {SdmapReach.Entries, :by_method, 3},
      {SdmapUml.Aspects, :callbacks, 3},
      {SdmapUml.Interceptors, :new, 3},
      {SdmapUml.Sequence, :proceeds, 2}
    ]

    input = input(5)
    modules = found |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    {_, counts} = SdmapTest.CallCount.by_function(modules, fn -> SdmapWebmap.Uml.files(input) end)
    assert Map.take(counts, found) == Map.new(found, &{&1, 1})
  end
end
