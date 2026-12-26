# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.GrowthTest do
  # Counts the calls of the functions of a module, in every process.
  use ExUnit.Case, async: false

  alias SdmapReach.Dispatch
  alias SdmapSdk.{Element, Link}

  test "the targets of n callers of an interface with n implementations grow with n" do
    assert growth(&interface/1) < 2.5
  end

  test "what n subclasses run of a method of their super class grows with n" do
    assert growth(&super_class/1) < 2.5
  end

  # How many times as many function calls 200 classes take as 100.
  defp growth(map), do: count(map.(200)) / count(map.(100))

  defp count({elements, links}) do
    # Only the functions of a loaded module are counted.
    Code.ensure_loaded!(Dispatch)
    functions = {Dispatch, :_, :_}
    :erlang.trace_pattern(functions, true, [:call_count])

    try do
      index = Dispatch.index(elements, links, Dispatch.implementations(elements, links))
      reached = Dispatch.reached(index, elements)
      assert map_size(reached) > 0
      _ = Dispatch.variants(index)

      Enum.sum_by(Dispatch.module_info(:functions), fn {name, arity} ->
        {:call_count, n} = :erlang.trace_info({Dispatch, name, arity}, :call_count)
        n
      end)
    after
      :erlang.trace_pattern(functions, false, [:call_count])
    end
  end

  # Port.run() with n classes that implement it, and n that call it on an
  # object that the map does not place.
  defp interface(n) do
    port = class("x.Port", %{"kind" => "interface"})
    run = method(port, "run", %{"access" => ["public", "abstract"]})

    implementing =
      for i <- 1..n do
        c = class("x.Port#{i}", %{"interfaces" => ["x.Port"]})
        {c, method(c, "run")}
      end

    calling =
      for i <- 1..n do
        c = class("x.Caller#{i}")
        {c, method(c, "go", calls(run, %{}))}
      end

    links = for {_, m} <- implementing, do: Link.new("implements", m.id, run.id)
    {[port, run | pairs(implementing ++ calling)], links}
  end

  # Base.go() calls step() on `this`, which n subclasses override.
  defp super_class(n) do
    base = class("x.Base", %{"access" => ["public", "abstract"]})
    step = method(base, "step", %{"access" => ["protected", "abstract"]})
    go = method(base, "go", calls(step, %{"this" => true}))

    below =
      for i <- 1..n do
        c = class("x.Sub#{i}", %{"super" => "x.Base"})
        {c, method(c, "step")}
      end

    links = for {_, m} <- below, do: Link.new("overrides", m.id, step.id)
    {[base, step, go | pairs(below)], links}
  end

  defp pairs(list), do: Enum.flat_map(list, &Tuple.to_list/1)

  defp calls(called, more) do
    call = Map.merge(%{"kind" => "call", "method" => called.key, "dispatch" => true}, more)
    %{"control_flow" => %{"nodes" => [%{"kind" => "initial"}, call]}}
  end

  defp class(key, attributes \\ %{}),
    do: Element.new("unit", "s", key, name: key, attributes: attributes)

  defp method(class, name, attributes \\ %{}) do
    Element.new("function", "s", "#{class.key}##{name}()V",
      name: "#{name}()",
      parent: class.id,
      attributes: attributes
    )
  end
end
