# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaArchive.QuietTest do
  # Not async: calls by other tests would count as well.
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.{Hierarchy, Quiet}

  defp class(name, methods, attributes \\ %{}) do
    methods = for {m, nodes, more} <- methods, do: method(m, nodes, more)

    Map.merge(
      %{name: name, kind: "class", access: [], super: "java.lang.Object", interfaces: []},
      attributes
    )
    |> Map.put(:methods, methods)
  end

  defp method(name, nodes, more) do
    flow = %{
      "nodes" => nodes,
      "edges" => [],
      "regions" => more[:regions] || [],
      "truncated" => more[:truncated] == true
    }

    flow = if nodes != nil, do: flow
    %{name: name, descriptor: "()V", access: more[:access] || ["public"], control_flow: flow}
  end

  defp call(key), do: %{"kind" => "call", "method" => key <> "()V"}

  # The calls that surely throw nothing, by the method that makes them.
  defp quiet(classes, unread \\ nil) do
    hierarchy = Hierarchy.new(classes, [], unread)

    resolved =
      for c <- classes,
          m <- c.methods,
          m.control_flow != nil,
          %{"method" => key} <- m.control_flow["nodes"],
          [class, name] = key |> String.replace_suffix("()V", "") |> String.split("#"),
          ref = {class, name, "()V"},
          into: %{},
          do: {ref, Hierarchy.resolve(hierarchy, ref)}

    for c <- Quiet.mark(classes, resolved, hierarchy, Hierarchy.overrides(hierarchy)),
        m <- c.methods,
        m.control_flow != nil,
        %{"throws" => false, "method" => key} <- m.control_flow["nodes"],
        do: {m.name, String.replace_suffix(key, "()V", "")}
  end

  @throw %{"kind" => "throw"}

  test "a call throws nothing if no code that it runs does" do
    code =
      class("a.A", [
        {"run", [call("a.A#draft"), call("a.A#check"), call("a.A#save"), call("a.A#cut")], %{}},
        {"draft", [%{"kind" => "create", "method" => "java.lang.Object#<init>()V"}], %{}},
        {"check", [call("a.A#deep")], %{}},
        {"deep", [@throw], %{}},
        {"save", [call("lib.Repository#save")], %{}},
        {"cut", [], %{truncated: true}},
        # It calls itself, and nothing else.
        {"again", [call("a.A#again")], %{}},
        # Made here, run elsewhere.
        {"lambda", [Map.put(call("a.A#draft"), "lambda", true)], %{}}
      ])

    assert quiet([code]) == [
             {"run", "a.A#draft"},
             {"draft", "java.lang.Object#<init>"},
             {"again", "a.A#again"}
           ]
  end

  test "what a handler for everything takes does not leave the method" do
    caught = &%{regions: [%{"nodes" => [0], "handler" => 1, "exception" => &1}]}
    body = [call("lib.Repository#save"), %{"kind" => "return"}]

    code =
      class("a.A", [
        {"run", [call("a.A#all"), call("a.A#some")], %{}},
        {"all", body, caught.("java.lang.Throwable")},
        {"some", body, caught.("java.lang.Exception")}
      ])

    assert quiet([code]) == [{"run", "a.A#all"}]
  end

  test "a method that overrides the called one counts, at any depth" do
    base = class("a.Base", [{"act", [], %{}}, {"run", [call("a.Base#act")], %{}}])
    sub = class("a.Sub", [{"act", [], %{}}], %{super: "a.Base"})
    deep = &class("a.Deep", [{"act", &1, %{}}], %{super: "a.Sub"})

    assert quiet([base, sub, deep.([])]) == [{"run", "a.Base#act"}]
    assert quiet([base, sub, deep.([@throw])]) == []
    # A class that could not be read may override it, if it may be below that class.
    assert quiet([base, sub], :any) == []
    assert quiet([base, sub], MapSet.new(["a.Sub", "a.Base", "java.lang.Object"])) == []
    assert quiet([base, sub], MapSet.new(["java.lang.Object"])) == [{"run", "a.Base#act"}]
  end

  test "a method whose calls the code does not show may throw" do
    run = {"run", [call("a.R#toString"), call("a.R#name")], %{}}
    methods = [{"toString", [], %{}}, {"name", [], %{}}, run]

    assert quiet([class("a.R", methods, %{kind: "record"})]) == [{"run", "a.R#name"}]
    assert quiet([class("a.R", methods, %{interfaces: ["groovy.lang.GroovyObject"]})]) == []
  end

  test "the work grows with the calls" do
    count = fn n ->
      methods = for i <- 1..n, do: {"m#{i}", [call("a.A#m#{i + 1}")], %{}}
      code = class("a.A", methods ++ [{"m#{n + 1}", [@throw], %{}}])
      hierarchy = Hierarchy.new([code])
      refs = for i <- 1..(n + 1), do: {"a.A", "m#{i}", "()V"}
      resolved = Map.new(refs, &{&1, {:ok, &1}})

      SdmapTest.CallCount.total([Quiet, Hierarchy, Enum, Map, MapSet], fn ->
        Quiet.mark([code], resolved, hierarchy, Hierarchy.overrides(hierarchy))
      end)
    end

    assert count.(400) < 2.2 * count.(200)
  end
end
