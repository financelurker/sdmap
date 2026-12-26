# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.WeavingTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{ClassFile, Weaving, Zip}

  doctest Weaving

  @fixtures Path.expand("fixtures/weaving", __DIR__)
  @options [control_flow: true, copies: true, paths: [], text_flow: true]

  setup_all do
    %{plain: classes("plain.jar", @options), woven: classes("woven.jar", @options)}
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
    m = method(classes, class, name)

    for a <- Map.get(classes[class].woven.advice, {m.name, m.descriptor}, []) do
      case a.method do
        {:copy, _descriptor, _lines} -> :copy
        {_class, called, _descriptor} -> Weaving.source_name(called)
      end
    end
  end

  test "a method with advice round its execution reads as before weaving", ctx do
    for name <- ~w(shop.Orders shop.Session shop.Store) do
      added = ctx.woven[name].methods -- ctx.plain[name].methods
      assert ctx.plain[name].methods -- ctx.woven[name].methods == []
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
    assert advice(ctx.woven, "shop.Orders", "after") == ["done", "failed", "returned"]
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

  test "advice within a method stays a call there, without what prepares it", ctx do
    assert calls(ctx.woven, "shop.Places", "beforeCall") == ~w(save call target)
    assert calls(ctx.woven, "shop.Places", "handler") == ~w(save handled)
    # Round the execution: not in the code; before the call: in the code.
    assert calls(ctx.woven, "shop.Places", "both") == ~w(save call target)
    assert advice(ctx.woven, "shop.Places", "both") == ["both"]
    # The advice may keep the call from being made: its copy shows it.
    assert calls(ctx.woven, "shop.Places", "aroundCall") == ["save", "wrapped_aroundBody1$advice"]
    assert "wrapped_aroundBody0" in calls(ctx.woven, "shop.Places", "wrapped_aroundBody1$advice")
  end

  test "the caller decides which advice stands for the execution" do
    woven = classes("woven.jar", advice: fn _advice -> :within end)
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

  test "a state that does not hold the class leaves it as it is" do
    assert Weaving.original(%{}) == nil

    for state <- [<<>>, <<0x53, 0>>, :binary.copy(<<0>>, 64), :binary.copy(<<0xFF>>, 64)],
        do: assert(Weaving.original(%{"org.aspectj.weaver.WeaverState" => state}) == nil)
  end
end
