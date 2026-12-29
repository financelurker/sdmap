# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapUml.AspectsGrowthTest do
  use ExUnit.Case, async: false

  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapUml.{Aspects, Sequence}

  defp element(type, key, more \\ []), do: Element.new(type, "s", key, [name: key] ++ more)

  # A method with `n` steps: at each, one method goes round, one runs before
  # and one after.
  defp intercepted(n) do
    [work, audit] = for c <- ~w(Work Audit), do: element("unit", c)
    [round, before, later] = for m <- ~w(a b c), do: element("function", m, parent: audit.id)
    steps = for i <- 1..n, do: element("function", "step#{i}", parent: work.id)

    flow = %{
      "nodes" => [
        %{"kind" => "initial"} | for(s <- steps, do: %{"kind" => "call", "method" => s.key})
      ],
      "edges" => for(i <- 0..(n - 1), do: %{"from" => i, "to" => i + 1})
    }

    run =
      element("function", "run", parent: work.id, attributes: %{"control_flow" => flow})

    links =
      for {step, i} <- Enum.with_index(steps, 1),
          link <- [
            Link.new("calls", run.id, step.id, %{"order" => i}),
            Aspect.intercepts(round.id, step.id, phase: "around", mechanism: "weaving"),
            Aspect.intercepts(before.id, step.id, phase: "before", mechanism: "weaving"),
            Aspect.intercepts(later.id, run.id, phase: "after", scope: %{"nodes" => [i]})
          ],
          do: link

    elements = [work, audit, round, before, later, run | steps]
    by_id = Map.new(elements, &{&1.id, &1})
    aspects = Sequence.aspects(elements, links)
    calls = Sequence.calls(links)
    entry = %{element: run, method: run}
    fn -> Sequence.mermaid(entry, 1, by_id, calls, %{}, %{}, %{}, aspects) end
  end

  test "the work grows with the steps that something intercepts" do
    count = fn n ->
      draw = intercepted(n)
      assert draw.() |> String.split("«aspect»") |> length() == 3 * n + 1
      SdmapTest.CallCount.total([Sequence, Aspects], draw)
    end

    [once, twice] = for n <- [50, 100], do: count.(n)
    assert twice / once < 2.2
  end

  test "the work grows with what runs on the events of an access" do
    count = fn n ->
      entries =
        for i <- 1..n do
          link = Link.new("intercepts", "c#{i}", "t", %{"phase" => "before", "order" => i})
          %{Aspects.entry(link, %{}) | label: "C#{i}", on: ["on event #{div(i, 4)}"]}
        end

      SdmapTest.CallCount.total(Aspects, fn -> Aspects.placed(entries) end)
    end

    [once, twice] = for n <- [200, 400], do: count.(n)
    assert twice / once < 2.2
  end
end
