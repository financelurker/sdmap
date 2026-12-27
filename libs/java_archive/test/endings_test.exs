# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.EndingsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{ClassFile, Endings, Exceptions, Hierarchy, Zip}

  # Classes built by javac from test/fixtures/control-flow/src (build.sh).
  @jar Path.expand("fixtures/control-flow/control-flow.jar", __DIR__)

  setup_all do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)

    classes =
      for entry <- entries, String.starts_with?(entry.name, "io/sdmap/flow/Endings") do
        {:ok, bytes} = Zip.read(jar, entry)
        {:ok, class} = ClassFile.parse(bytes, control_flow: true)
        class
      end

    %{classes: classes, methods: classes |> apply_endings() |> methods()}
  end

  defp apply_endings(classes) do
    hierarchy = Hierarchy.new(classes)

    refs = for c <- classes, m <- c.methods, {ref, _kind} <- m.invocations, uniq: true, do: ref
    Endings.apply(classes, Map.new(refs, &{&1, Hierarchy.resolve(hierarchy, &1)}), hierarchy)
  end

  defp methods(classes) do
    class = Enum.find(classes, &(&1.name == "io.sdmap.flow.Endings"))
    Map.new(class.methods, &{&1.name, &1})
  end

  # The nodes that the flow enters from each node, both by a short name.
  defp ways(method) do
    %{"nodes" => nodes, "edges" => edges} = method.control_flow
    name = fn i -> nodes |> Enum.at(i) |> name() end

    edges
    |> Enum.group_by(&name.(&1["from"]), &name.(&1["to"]))
    |> Map.new(fn {from, to} -> {from, Enum.sort(to)} end)
  end

  defp name(%{"kind" => "call", "method" => key}),
    do: key |> String.split("#") |> List.last() |> String.split("(") |> hd()

  defp name(%{"kind" => kind}), do: kind

  defp calls(method), do: for({{_, name, _}, _kind} <- method.invocations, do: name)

  test "leads a throw to the handler that catches it", %{methods: m} do
    assert %{"throw" => ["b"]} = ways(m["caught"])
    assert %{"throw" => ["c"]} = ways(m["outer"])
    refute is_map_key(ways(m["missed"]), "throw")
  end

  test "leads a throw past a catch that does nothing, not to the next one", %{methods: m} do
    assert %{"throw" => ["merge"], "merge" => ["c"]} = ways(m["ignored"])

    assert [%{"exception" => "io.sdmap.flow.Endings$Own"}, %{"exception" => runtime}] =
             m["ignored"].control_flow["regions"]

    assert runtime == "java.lang.RuntimeException"
  end

  test "a loop that only an exception leads to starts with a merge", %{methods: m} do
    flow = m["waits"].control_flow
    assert %{"merge" => ["b"], "b" => ["merge"]} = ways(m["waits"])
    assert [%{"handler" => handler}] = flow["regions"]
    assert %{"kind" => "merge"} = Enum.at(flow["nodes"], handler)
  end

  test "leads a throw to a handler that may catch it", %{methods: m} do
    assert %{"throw" => ["b"]} = ways(m["perhaps"])
  end

  test "joins several throws in a merge, where the region's handler starts", %{methods: m} do
    flow = m["twice"].control_flow
    assert %{"throw" => ["merge", "merge"], "merge" => ["b", "return"]} = ways(m["twice"])
    assert [%{"handler" => handler}] = flow["regions"]
    assert %{"kind" => "merge"} = Enum.at(flow["nodes"], handler)
  end

  test "ends the flow at an exit, and the branches after it do not join", %{methods: m} do
    assert ways(m["exits"]) == %{
             "initial" => ["p"],
             "p" => ["decision"],
             "decision" => ["a", "exit"],
             "exit" => ["final"],
             "a" => ["return"],
             "return" => ["final"]
           }
  end

  test "drops what comes after a call that never returns, with its calls", %{methods: m} do
    assert ways(m["quits"]) == %{"initial" => ["a"], "a" => ["quit"], "quit" => ["final"]}
    assert calls(m["quits"]) == ["a", "quit"]

    assert ways(m["fails"]) == %{
             "initial" => ["a"],
             "a" => ["failLater"],
             "failLater" => ["throw"]
           }

    assert calls(m["fails"]) == ["a", "failLater", "b"]
    assert calls(m["afterLoop"]) == ["loops"]
  end

  test "leads a call that always throws to its handler", %{methods: m} do
    assert %{"failLater" => ["throw"], "throw" => ["b"]} = ways(m["failsCaught"])
    assert [%{"nodes" => [1, 2], "handler" => 4}] = m["failsCaught"].control_flow["regions"]
    assert calls(m["failsCaught"]) == ["failLater", "a", "b"]
  end

  test "goes on after a call where an overriding method returns", %{methods: m} do
    assert %{"go" => ["a"]} = ways(m["dispatched"])
    assert calls(m["stopped"]) == ["stop", "a"]
  end

  test "drops a handler that nothing in its region leads to", %{methods: m} do
    assert calls(m["otherType"]) -- ["<init>"] == ["b"]
    assert calls(m["whileCreated"]) -- ["<init>"] == ["a", "b"]
    assert "a" in calls(m["byCode"]) and "b" in calls(m["byCode"])
    assert "a" in calls(m["parsed"])
    assert Enum.sort(calls(m["shadowed"])) == ["a", "b", "c"]
  end

  test "keeps a call that an aspect may let run after a call that always throws", %{methods: m} do
    assert calls(m["given"]) == ["number", "use"]
    refute is_map_key(m["quits"].control_flow, "returning")

    # Behind `failLater`, `a` runs, not `b`, which stands in the handler.
    %{"nodes" => nodes, "returning" => returning} = m["failsCaught"].control_flow
    named = fn i -> nodes |> Enum.at(i) |> name() end

    assert ["failLater", "a"] ==
             returning |> Enum.map(&named.(&1["from"])) |> Enum.reject(&(&1 == "return"))
  end

  test "leaves the way that the class of a new object goes", %{methods: m} do
    assert Enum.sort(calls(m["instance"]) -- ["<init>"]) == ["a", "c"]
    assert Enum.sort(calls(m["anyInstance"])) == ["a", "b"]
    refute is_map_key(m["instance"].control_flow, "tested")
  end

  test "keeps node references and regions within the graph", %{methods: m} do
    for {_name, %{control_flow: %{"nodes" => nodes} = flow}} <- m do
      n = length(nodes)
      for e <- flow["edges"], do: assert(e["from"] < n and e["to"] < n)
      for r <- flow["regions"], i <- [r["handler"] | r["nodes"]], do: assert(i < n)
    end
  end

  test "does not depend on the order of the classes", %{classes: classes, methods: m} do
    assert classes |> Enum.reverse() |> apply_endings() |> methods() == m
  end

  test "tells whether a handler catches an exception" do
    supers = %{"x.Own" => "java.lang.IllegalStateException", "x.Lib" => "lib.Error"}

    assert Exceptions.caught({:exactly, "x.Own"}, "java.lang.RuntimeException", supers) == :yes
    assert Exceptions.caught({:exactly, "x.Own"}, "java.io.IOException", supers) == :no
    assert Exceptions.caught({:below, "java.lang.Exception"}, "x.Own", supers) == :maybe
    assert Exceptions.caught({:exactly, "x.Lib"}, "java.lang.RuntimeException", supers) == :maybe
    assert Exceptions.caught({:exactly, "x.Lib"}, "x.Own", supers) == :no
    assert Exceptions.caught(:unknown, "any", supers) == :yes
    assert Exceptions.caught(:unknown, "x.Own", supers) == :maybe
  end
end
