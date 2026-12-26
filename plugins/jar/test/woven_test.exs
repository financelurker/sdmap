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
          do: link

    assert Enum.all?(found, &(&1.attributes["mechanism"] == "weaving"))

    for link <- Enum.sort_by(found, & &1.attributes["order"]) do
      [aspect, _] = keys[link.from] |> String.split("#")
      "shop.aspect." <> name = aspect

      {name, link.attributes["phase"],
       link.attributes |> Map.take(["heuristic", "proceeds"]) |> Map.values()}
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
    assert calls(ctx, "onlyCall") == ["shop.aspect.Limits#call", "shop.Places#target"]
    assert advice(ctx, "shop.Places#both") == [{"Limits", "before", []}]
    assert calls(ctx, "both") == ~w(shop.Store#save shop.aspect.Limits#call shop.Places#target)
    assert calls(ctx, "handler") == ~w(shop.Store#save shop.aspect.Limits#handled)

    assert calls(ctx, "fields") ==
             ~w(shop.aspect.Limits#written shop.Store#save shop.aspect.Limits#read)
  end

  test "the classes are as before weaving, without what the compiler added", ctx do
    woven = Map.new(ctx.woven.elements, &{&1.key, &1})

    for %{key: "shop." <> _ = key} = element <- ctx.plain.elements,
        element.type in ["unit", "function"],
        not String.starts_with?(key, "shop.Places") do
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
             "shop.aspect.Limits#wrapped"
           ]
  end

  test "the result does not depend on how many classes are read at once", ctx do
    input = @fixtures |> Path.join("woven.jar") |> File.read!() |> TestHelper.input()
    assert Analyzer.analyze(input, max_concurrency: 1) == {:ok, ctx.woven}
  end
end
