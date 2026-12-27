# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.WovenTest do
  use ExUnit.Case, async: true

  alias SdmapJar.{Analyzer, TestHelper}

  @fixtures Path.expand("../../../libs/java_archive/test/fixtures/weaving", __DIR__)

  setup_all do
    {:ok, woven} = analyze("woven.jar")
    {:ok, plain} = analyze("plain.jar")
    %{woven: woven, plain: plain, keys: Map.new(woven.elements, &{&1.id, &1.key})}
  end

  defp analyze(jar),
    do: @fixtures |> Path.join(jar) |> File.read!() |> TestHelper.input() |> Analyzer.analyze()

  # The advice of a method, the outermost first: the aspect and phase, and
  # what is not as usual.
  defp advice(%{woven: map, keys: keys}, method) do
    found =
      for %{type: "intercepts"} = link <- map.links,
          String.starts_with?(keys[link.to], method <> "("),
          not is_map_key(link.attributes, "scope"),
          do: link

    assert Enum.all?(found, &(&1.attributes["mechanism"] == "weaving"))

    for link <- Enum.sort_by(found, & &1.attributes["order"]) do
      [aspect, _] = keys[link.from] |> String.split("#")
      "shop.aspect." <> name = aspect

      {name, link.attributes["phase"],
       link.attributes |> Map.take(["heuristic", "proceeds"]) |> Map.values()}
    end
  end

  # The advice at steps of a method of `Places`: its name, phase and what is
  # not as usual, with the kinds and lines of the steps.
  defp steps(%{woven: map, keys: keys}, method) do
    %{id: id, attributes: %{"control_flow" => %{"nodes" => nodes}}} =
      Enum.find(map.elements, &String.starts_with?(&1.key, "shop.Places##{method}("))

    links =
      for %{type: "intercepts", to: ^id, attributes: %{"scope" => %{"nodes" => _}}} = l <-
            map.links,
          do: l

    for %{attributes: a} = l <-
          Enum.sort_by(links, &{&1.attributes["scope"], &1.attributes["order"]}) do
      [_, name] = Regex.run(~r/#(\w+)/, keys[l.from])
      at = for i <- a["scope"]["nodes"], n = Enum.at(nodes, i), do: {n["kind"], n["line"]}
      {name, a["phase"], a |> Map.take(["heuristic", "proceeds"]) |> Map.values(), at}
    end
  end

  defp calls(%{woven: map, keys: keys}, method) do
    links = for %{type: "calls"} = l <- map.links, keys[l.from] =~ "shop.Places##{method}(", do: l

    for l <- Enum.sort_by(links, & &1.attributes["order"]),
        do: keys[l.to] |> String.split("(") |> hd()
  end

  test "woven advice intercepts the methods, from the outside in", ctx do
    assert advice(ctx, "shop.Orders#layers") == [
             {"Audit", "before", []},
             {"Limits", "after_returning", []},
             {"Limits", "around", []},
             {"Inner", "around", []}
           ]

    assert advice(ctx, "shop.Orders#<init>") == [{"Audit", "before", []}]
    assert advice(ctx, "shop.Orders#hidden") == [{"Audit", "before", []}]
    assert advice(ctx, "shop.Orders#audited") == [{"Audit", "before", []}]
    assert advice(ctx, "shop.Session#use") == [{"PerSession", "before", []}]
  end

  test "what only the run decides is possible", ctx do
    assert advice(ctx, "shop.Orders#tested") == [{"Limits", "before", [true]}]
    assert advice(ctx, "shop.Orders#inFlow") == [{"Audit", "before", [true]}]
    # A copy of one of two advices that take the same: told by its lines.
    assert advice(ctx, "shop.Orders#shared") == [{"Audit", "around", ["possible"]}]
    assert advice(ctx, "shop.Orders#around") == [{"Audit", "around", []}]
  end

  test "the pointcut tells the execution of a method from a place within it", ctx do
    assert advice(ctx, "shop.Places#onlyCall") == []
    assert calls(ctx, "onlyCall") == ["shop.Places#target"]
    assert steps(ctx, "onlyCall") == [{"call", "before", [], [{"call", 17}]}]
    assert advice(ctx, "shop.Places#both") == [{"Limits", "before", []}]
    assert calls(ctx, "both") == ~w(shop.Store#save shop.Places#target)
    assert steps(ctx, "both") == [{"call", "before", [], [{"call", 42}]}]
  end

  test "advice at a call, a field, a new object or a handler intercepts that step", ctx do
    assert steps(ctx, "beforeCall") == [{"call", "before", [], [{"call", 12}]}]
    assert steps(ctx, "aroundCall") == [{"wrapped", "around", ["possible"], [{"call", 22}]}]
    assert steps(ctx, "created") == [{"created", "before", [], [{"create", 63}]}]
    assert steps(ctx, "handler") == [{"handled", "before", [], [{"call", 35}]}]

    assert steps(ctx, "fields") == [
             {"written", "before", [], [{"write", 26}]},
             {"read", "before", [], [{"read", 28}]}
           ]

    assert steps(ctx, "several") == [
             {"round", "around", [], [{"call", 56}]},
             {"failed", "after_throwing", [], [{"call", 56}]},
             {"behind", "after", [], [{"call", 56}]}
           ]
  end

  test "a place that is no step names the next one, possible if that is reached another way",
       ctx do
    assert steps(ctx, "counted") == [{"counted", "before", [], [{"call", 70}]}]
    assert steps(ctx, "handlers") == [{"caught", "before", [true], [{"merge", nil}]}]
  end

  test "one link stands for the execution and the steps, with what differs there", ctx do
    everywhere =
      for %{type: "intercepts", attributes: a} = l <- ctx.woven.links,
          ctx.keys[l.from] =~ "#everywhere(",
          do: Map.take(a, ~w(phase order scope))

    assert everywhere == [
             %{
               "phase" => "after",
               "scope" => %{
                 "execution" => true,
                 "nodes" => [
                   %{"node" => 1, "order" => 2},
                   # Behind the static field, which is no step.
                   %{"node" => 2, "order" => 2, "phase" => "before"}
                 ]
               }
             }
           ]

    for map <- [ctx.woven, ctx.plain] do
      links = Enum.filter(map.links, &(&1.type == "intercepts"))
      assert links == Enum.uniq_by(links, &{&1.from, &1.to})
    end
  end

  test "the places of the compiler are not in the map", ctx do
    for %{attributes: %{"control_flow" => %{"nodes" => nodes}}} <- ctx.woven.elements,
        do: refute(Enum.any?(nodes, &is_map_key(&1, "woven")))
  end

  test "the classes are as before weaving, without what the compiler added", ctx do
    woven = Map.new(ctx.woven.elements, &{&1.key, &1})

    for %{key: "shop." <> _ = key} = element <- ctx.plain.elements,
        element.type in ["unit", "function"] do
      assert woven[key] == element
    end

    added =
      for {"shop." <> _ = key, _} <- woven,
          key =~ ~r/aspectOf|hasAspect|Ajc|ajcMight|Clinit|perObject|<clinit>/,
          do: key

    # The author's own method.
    assert added == ["shop.Orders#aspectOf()Lshop/Orders;"]
  end

  test "an aspect in AspectJ's language has the names of its source", ctx do
    names =
      for %{type: "function", key: "shop.aspect.Inner#" <> _} = e <- ctx.woven.elements,
          do: e.name

    assert Enum.sort(names) == [
             "Inner()",
             "around(String, AroundClosure)",
             "before()",
             "declared(Orders)",
             "declared(Orders)",
             "layers(String)",
             "proceed(String, AroundClosure)"
           ]
  end

  test "@Around advice says where it goes on to the method", ctx do
    proceeding =
      for %{type: "function", attributes: %{"steps" => steps}} = e <- ctx.woven.elements,
          Enum.any?(steps, &(&1["kind"] == "proceed")),
          do: e.key |> String.split("(") |> hd()

    assert Enum.sort(proceeding) == [
             "shop.aspect.Audit#cached",
             "shop.aspect.Audit#lambda$0",
             "shop.aspect.Audit#later",
             "shop.aspect.Audit#timed",
             "shop.aspect.Inner#ajc$around$shop_aspect_Inner$1$efd69536",
             "shop.aspect.Inner#ajc$around$shop_aspect_Inner$1$efd69536proceed",
             "shop.aspect.Limits#limited",
             "shop.aspect.Limits#wrapped",
             "shop.aspect.Steps#round"
           ]
  end

  test "the result does not depend on how many classes are read at once", ctx do
    input = @fixtures |> Path.join("woven.jar") |> File.read!() |> TestHelper.input()
    assert Analyzer.analyze(input, max_concurrency: 1) == {:ok, ctx.woven}
  end
end
