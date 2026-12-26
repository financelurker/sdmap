# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.WeavingTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{ClassFile, Weaving, Zip}

  doctest Weaving

  @fixtures Path.expand("fixtures/weaving", __DIR__)
  @options [control_flow: true, copies: true, paths: [], text_flow: true]

  setup_all do
    woven = classes("woven.jar", [advice: &decide/1] ++ @options)
    %{plain: classes("plain.jar", @options), woven: woven}
  end

  @within %{
    "shop.aspect.Limits" => %{
      "call" => :before,
      "handled" => :handler,
      "read" => :before,
      "written" => :before
    },
    "shop.aspect.Steps" => %{
      "behind" => :after,
      "caught" => :handler,
      "counted" => :before,
      "created" => :before,
      "failed" => :after
    }
  }

  # What the pointcuts of the aspects say.
  defp decide(%{method: {:copy, _, _} = copy, place: place}),
    do: if(place == :within, do: {:within, copy, :around}, else: {:execution, copy})

  defp decide(%{aspect: aspect, method: {_, name, _} = method}) do
    case @within[aspect][name] do
      nil -> {:execution, method}
      side -> {:within, method, side}
    end
  end

  defp classes(jar, options) do
    bytes = File.read!(Path.join(@fixtures, jar))
    {:ok, entries, []} = Zip.entries(bytes, Zip.default_limits())

    for %{name: name} = entry <- entries, String.ends_with?(name, ".class"), into: %{} do
      {:ok, content} = Zip.read(bytes, entry)
      {:ok, class} = ClassFile.parse(content, options)
      {class.name, class}
    end
  end

  defp method(classes, class, name), do: Enum.find(classes[class].methods, &(&1.name == name))

  defp calls(classes, class, name),
    do: for({_, called, _} <- method(classes, class, name).call_order, do: called)

  defp advice(classes, class, name) do
    for a <- woven(classes, class, name), do: called(a.method)
  end

  defp woven(classes, class, name) do
    m = method(classes, class, name)
    Map.get(classes[class].woven.advice, {m.name, m.descriptor}, [])
  end

  defp called({:copy, _descriptor, _lines}), do: :copy
  defp called({_class, called, _descriptor}), do: Weaving.source_name(called)

  # The advice at steps of a method of `Places`: whether it runs in front of
  # the step, and the step as the kind and the line of its node, and whether
  # the node is that step or the next one.
  defp steps(classes, name) do
    nodes = method(classes, "shop.Places", name).control_flow["nodes"]

    for %{step: %{at: at, front: front?}} = a <- woven(classes, "shop.Places", name) do
      [step] =
        for %{"woven" => places} = n <- nodes, [^at, at?] <- places do
          {n["kind"], n["line"], at?}
        end

      {called(a.method), if(front?, do: :front, else: :at), step}
    end
  end

  defp without_places(%{control_flow: %{"nodes" => nodes} = flow} = method) do
    nodes = Enum.map(nodes, &Map.delete(&1, "woven"))
    %{method | control_flow: %{flow | "nodes" => nodes}}
  end

  defp without_places(method), do: method

  test "a method with advice round its execution reads as before weaving", ctx do
    for name <- ~w(shop.Orders shop.Session shop.Store shop.Places) do
      methods = Enum.map(ctx.woven[name].methods, &without_places/1)
      added = methods -- ctx.plain[name].methods
      assert ctx.plain[name].methods -- methods == []
      # The aspect declares it for the class.
      assert Enum.map(added, & &1.name) == if(name == "shop.Orders", do: ["declared"], else: [])

      assert Map.drop(ctx.woven[name], [:methods, :woven, :references]) ==
               Map.drop(ctx.plain[name], [:methods, :woven, :references])
    end

    assert ctx.plain["shop.Orders"].woven == nil

    assert ctx.woven["shop.Orders"].references -- ctx.plain["shop.Orders"].references == [
             "shop.aspect.Inner"
           ]
  end

  test "the advice of a method comes from the outside in", ctx do
    assert advice(ctx.woven, "shop.Orders", "layers") == ["logged", "counted", "limited", :copy]
    assert advice(ctx.woven, "shop.Orders", "before") == ["before", "before"]
    assert advice(ctx.woven, "shop.Orders", "after") == ["done", "failed", "returned", "caught"]
    assert advice(ctx.woven, "shop.Orders", "<init>") == ["created"]
    assert advice(ctx.woven, "shop.Orders", "inClosure") == ["later"]
    assert advice(ctx.woven, "shop.Orders", "hidden") == ["hidden"]
    assert advice(ctx.woven, "shop.Orders", "around") == [:copy]
    assert advice(ctx.woven, "shop.Orders", "untouched") == []
  end

  test "a test before the advice makes it conditional, an aspect of its own object does not",
       ctx do
    conditional = fn class ->
      for {{name, _}, advice} <- ctx.woven[class].woven.advice,
          Enum.any?(advice, & &1.conditional),
          do: name
    end

    assert Enum.sort(conditional.("shop.Orders")) == ["inFlow", "tested"]
    assert conditional.("shop.Session") == []
  end

  test "advice within a method is at the step of the method's own code", ctx do
    assert steps(ctx.woven, "beforeCall") == [{"call", :at, {"call", 12, true}}]
    assert steps(ctx.woven, "onlyCall") == [{"call", :at, {"call", 17, true}}]
    assert steps(ctx.woven, "aroundCall") == [{:copy, :at, {"call", 22, true}}]

    assert steps(ctx.woven, "fields") == [
             {"written", :at, {"write", 26, true}},
             {"read", :at, {"read", 28, true}}
           ]

    assert steps(ctx.woven, "created") == [{"created", :at, {"create", 63, true}}]
    assert steps(ctx.woven, "both") == [{"call", :at, {"call", 42, true}}]
    assert advice(ctx.woven, "shop.Places", "both") == ["both", "call"]
  end

  test "several advices at one step come from the outside in", ctx do
    at = {"call", 56, true}

    assert steps(ctx.woven, "several") == [
             {:copy, :at, at},
             {"failed", :at, at},
             {"behind", :at, at}
           ]
  end

  test "a place that is no step names the next one", ctx do
    assert steps(ctx.woven, "handler") == [{"handled", :front, {"call", 35, false}}]
    assert steps(ctx.woven, "counted") == [{"counted", :at, {"call", 70, false}}]
    # Behind the empty handler, where the ways join.
    assert steps(ctx.woven, "handlers") == [{"caught", :front, {"merge", nil, false}}]
  end

  test "advice that the caller does not know stays a call, without what prepares it" do
    woven = classes("woven.jar", @options)
    assert calls(woven, "shop.Places", "beforeCall") == ~w(save call target)
    assert calls(woven, "shop.Places", "handler") == ~w(save handled)
    # Round the execution: not in the code; before the call: in the code.
    assert calls(woven, "shop.Places", "both") == ~w(save call target)
    assert advice(woven, "shop.Places", "both") == ["both"]
    # The advice may keep the call from being made: its copy shows it.
    assert calls(woven, "shop.Places", "aroundCall") == ["save", "wrapped_aroundBody1$advice"]
    assert "wrapped_aroundBody0" in calls(woven, "shop.Places", "wrapped_aroundBody1$advice")
  end

  test "the caller decides which advice stands for the execution" do
    woven = classes("woven.jar", advice: fn _advice -> :unknown end)
    assert advice(woven, "shop.Orders", "before") == []

    assert calls(woven, "shop.Orders", "before") == [
             "before",
             "ajc$before$shop_aspect_Inner$2$b13d8e3c",
             "save"
           ]
  end

  test "an aspect keeps its advice and loses what the compiler added", ctx do
    names = fn class -> Enum.map(ctx.woven[class].methods, & &1.name) end
    assert Enum.sort(names.("shop.aspect.PerSession")) == ["<init>", "used"]
    assert ctx.woven["shop.aspect.PerSession"].fields == []
    refute Enum.any?(names.("shop.aspect.Inner"), &(&1 in ~w(aspectOf hasAspect <clinit>)))
    # The author's own method of that name stays.
    assert "aspectOf" in names.("shop.Orders")
  end

  test "the places at which AspectJ can weave, only if asked for", ctx do
    classes = classes("plain.jar", [join_points: true] ++ @options)
    points = fn class, name -> method(classes, class, name).join_points end

    named = fn class, name ->
      for %{kind: kind, ref: ref} <- points.(class, name),
          do: {kind, if(is_tuple(ref), do: elem(ref, 1), else: ref)}
    end

    assert named.("shop.Places", "fields") == [set: "field", call: "save", get: "field"]
    assert named.("shop.Places", "counted") == [call: "save", set: "count", call: "save"]
    assert named.("shop.Places", "created") == [call: "<init>", call: "toString"]

    assert named.("shop.Places", "handler") ==
             [call: "save", call: "save", handler: "java.lang.IllegalArgumentException"]

    # The constructor of the super class is no place.
    assert named.("shop.Places", "<init>") == []

    assert [true, false, true] = for(p <- points.("shop.Places", "beforeCall"), do: p.static)

    # Each is a step of the control flow, which has it.
    for name <- ~w(beforeCall handlers nested created),
        flow = method(classes, "shop.Places", name).control_flow,
        at = for(n <- flow["nodes"], [at | _] <- n["woven"] || [], do: at),
        do: assert(Enum.sort(at) == Enum.sort(for(p <- points.("shop.Places", name), do: p.at)))

    for {_, class} <- ctx.plain, m <- class.methods, do: assert(m.join_points == [])
  end

  test "a state that does not hold the class leaves it as it is" do
    assert Weaving.original(%{}) == nil

    for state <- [<<>>, <<0x53, 0>>, :binary.copy(<<0>>, 64), :binary.copy(<<0xFF>>, 64)],
        do: assert(Weaving.original(%{"org.aspectj.weaver.WeaverState" => state}) == nil)
  end
end
