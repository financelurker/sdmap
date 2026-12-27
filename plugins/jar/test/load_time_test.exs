# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.LoadTimeTest do
  use ExUnit.Case, async: true

  alias SdmapJar.{Analyzer, LoadTime, TestHelper}

  @fixtures Path.expand("../../../libs/java_archive/test/fixtures/weaving", __DIR__)
  @aop_xml "META-INF/aop.xml"

  setup_all do
    {:ok, loaded} = analyze("load-time.jar")
    %{loaded: loaded}
  end

  defp analyze(jar),
    do: @fixtures |> Path.join(jar) |> File.read!() |> TestHelper.input() |> Analyzer.analyze()

  # The advice and the methods it intercepts, with phase, `proceeds` and the
  # steps, without their order, which only the compiler tells.
  defp advice(%{elements: elements, links: links}) do
    keys = Map.new(elements, &{&1.id, &1.key})

    for %{type: "intercepts"} = l <- links, into: %{} do
      "shop.aspect." <> from = keys[l.from] |> String.split("(") |> hd()

      {{from, keys[l.to] |> String.split("(") |> hd()},
       {l.attributes["phase"], l.attributes["proceeds"], scope(l.attributes["scope"])}}
    end
  end

  defp scope(nil), do: nil

  defp scope(%{"nodes" => steps} = scope) do
    steps =
      for step <- steps,
          do: if(is_map(step), do: {step["node"], step["phase"]}, else: {step, nil})

    {scope["execution"], steps}
  end

  defp messages(diagnostics, code), do: for(d <- diagnostics, d.code == code, do: d.message)

  test "aop.xml names the aspects that the compiler would weave at the same places", ctx do
    {:ok, woven} = analyze("woven.jar")
    # Inner.aj is only for the compiler of AspectJ, the others only for aop.xml.
    compiled = Map.reject(advice(woven), fn {{from, _}, _} -> from =~ "Inner" end)

    {defined, both} =
      Map.split_with(advice(ctx.loaded), fn {{f, _}, _} -> f =~ ~r/Every|Temp/ end)

    assert both == compiled
    assert Enum.count(both, fn {_, {_, _, scope}} -> scope != nil end) == 20

    assert Map.keys(defined) == [
             {"Everywhere#entered", "shop.Session#use"},
             {"Template#applied", "shop.Orders#untouched"}
           ]
  end

  test "they are possible, and a warning says why", ctx do
    links = Enum.filter(ctx.loaded.links, &(&1.type == "intercepts"))
    assert Enum.all?(links, &(&1.attributes["heuristic"] == true))
    assert Enum.all?(links, &(&1.attributes["mechanism"] == "weaving"))

    assert [message] = messages(ctx.loaded.diagnostics, :aspect_load_time)
    assert message =~ "META-INF/aop.xml names 6 aspects"
  end

  test "advice at places that are no step and unknown aspects get a warning", ctx do
    messages = messages(ctx.loaded.diagnostics, :aspect_not_linked)

    for %{type: "function"} = e <- ctx.loaded.elements,
        node <- e.attributes["control_flow"]["nodes"] || [],
        do: refute(is_map_key(node, "woven"))

    refute Enum.any?(messages, &(&1 =~ "selects places"))
    assert Enum.any?(messages, &(&1 =~ "com.library.Metrics"))
    assert messages(ctx.loaded.diagnostics, :unresolved_pointcut) == []
  end

  describe "with @EnableLoadTimeWeaving" do
    setup ctx do
      files = [{@aop_xml, File.read!(Path.join([@fixtures, "load-time", @aop_xml]))}]
      read = fn _ -> :none end

      switched = fn values ->
        elements =
          for e <- ctx.loaded.elements do
            if e.key == "shop.Store" do
              type = "org.springframework.context.annotation.EnableLoadTimeWeaving"
              put_in(e.attributes["annotations"], [%{"type" => type, "values" => values}])
            else
              e
            end
          end

        {_, links, diagnostics} = LoadTime.links(elements, files, read, [], %{"source" => "app"})
        keys = Map.new(elements, &{&1.id, &1.key})
        possible = for l <- links, l.attributes["heuristic"], do: keys[l.to]
        {length(links), Enum.sort(possible), messages(diagnostics, :aspect_load_time)}
      end

      %{switched: switched}
    end

    test "they are sure, but for what only the run decides", ctx do
      {_, possible, warnings} = ctx.switched.(%{})

      assert possible == [
               "shop.Orders#inFlow()V",
               "shop.Orders#tested()V",
               "shop.Session#use()V"
             ]

      assert warnings == []
    end

    test "that switches weaving off, they stay possible", ctx do
      {all, possible, [_]} =
        ctx.switched.(%{
          "aspectjWeaving" => %{"enum" => "x.AspectJWeaving", "constant" => "DISABLED"}
        })

      assert length(possible) == all
    end
  end

  test "nothing changes without aop.xml", ctx do
    assert LoadTime.links(ctx.loaded.elements, [], fn _ -> :none end, [], %{}) ==
             {ctx.loaded.elements, [], []}
  end
end
