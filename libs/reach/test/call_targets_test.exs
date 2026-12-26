# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.CallTargetsTest do
  use ExUnit.Case, async: true

  alias SdmapReach.{CallTargets, Dispatch}
  alias SdmapSdk.{Element, Link}

  # Port.run() with n classes that implement it. App.go() calls it on an
  # object that the map does not place, App.first() on the first of them,
  # and the lambda in App.later() on what the method around it gets. Base.on()
  # calls step() on `this`, which Below overrides.
  defp map(n) do
    port = class("x.Port", %{"kind" => "interface"})
    run = method(port, "run", %{"access" => ["public", "abstract"]})
    ports = for i <- 1..n, do: class("x.Port#{i}", %{"interfaces" => ["x.Port"]})
    runs = for c <- ports, do: method(c, "run")

    app = class("x.App")
    call = %{"kind" => "call", "method" => run.key, "dispatch" => true}
    made = %{"kind" => "create", "class" => hd(ports).key}
    body = method(app, "lambda$later$0", flow([call], %{"access" => ["private", "synthetic"]}))
    lambda = %{"kind" => "call", "lambda" => true, "method" => body.key}

    callers = [
      method(app, "go", flow([call])),
      method(app, "first", flow([made, Map.put(call, "on", %{"node" => 1})])),
      method(app, "later", flow([lambda])),
      body
    ]

    base = class("x.Base")
    below = class("x.Below", %{"super" => "x.Base"})
    [step, own] = for c <- [base, below], do: method(c, "step")
    this = %{"kind" => "call", "method" => step.key, "dispatch" => true, "this" => true}
    on = method(base, "on", flow([this]))

    links = [
      Link.new("overrides", own.id, step.id)
      | for(m <- runs, do: Link.new("implements", m.id, run.id))
    ]

    {[port, run, app, base, below, step, own, on] ++ ports ++ runs ++ callers, links}
  end

  test "what is kept says the same as the index of the whole map" do
    {elements, links} = map(3)
    index = Dispatch.index(elements, links, Dispatch.implementations(elements, links))
    by_id = Map.new(elements, &{&1.id, &1})
    targets = CallTargets.find(elements, links)

    assert CallTargets.index(targets, elements) == index
    assert CallTargets.reached(targets) == Dispatch.reached(index, elements)
    assert CallTargets.certain(targets) == Dispatch.certain(index, links)
    assert CallTargets.implementations(targets, by_id) == index.implementations

    assert %{} = variants = CallTargets.variants(targets, by_id)
    assert variants == Dispatch.variants(index)
    assert map_size(variants) == 1
  end

  test "the methods of each call, one list for all calls that reach the same" do
    {elements, links} = map(3)
    by_id = Map.new(elements, &{&1.id, &1})
    ids = Map.new(elements, &{&1.key, &1.id})
    methods = elements |> CallTargets.find(links) |> CallTargets.methods(by_id)
    at = fn from -> methods[{ids["x.App##{from}()V"], ids["x.Port#run()V"]}] end

    assert Enum.map(at.("go"), & &1.key) == for(i <- 1..3, do: "x.Port#{i}#run()V")
    assert Enum.map(at.("first"), & &1.key) == ["x.Port1#run()V"]
  end

  test "it does not depend on the order of the elements and links" do
    {elements, links} = map(3)
    found = CallTargets.find(elements, links)
    assert CallTargets.reached(found) != %{}

    for _ <- 1..5 do
      other = CallTargets.find(Enum.shuffle(elements), Enum.shuffle(links))
      assert CallTargets.reached(other) == CallTargets.reached(found)
      assert CallTargets.certain(other) == CallTargets.certain(found)

      assert CallTargets.index(other, elements).groups |> Map.values() |> Enum.sort() ==
               CallTargets.index(found, elements).groups |> Map.values() |> Enum.sort()
    end
  end

  test "it holds no element" do
    {elements, links} = map(3)
    refute elements |> CallTargets.find(links) |> element?()
  end

  defp element?(%Element{}), do: true
  defp element?(%MapSet{} = set), do: set |> MapSet.to_list() |> element?()
  defp element?(%{} = map), do: map |> Map.delete(:__struct__) |> Map.to_list() |> element?()
  defp element?(list) when is_list(list), do: Enum.any?(list, &element?/1)
  defp element?(tuple) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> element?()
  defp element?(_other), do: false

  defp flow(nodes, attributes \\ %{}),
    do: Map.put(attributes, "control_flow", %{"nodes" => [%{"kind" => "initial"} | nodes]})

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
