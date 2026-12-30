# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapWebmap.FramesTest do
  use ExUnit.Case, async: false

  alias SdmapSdk.{Element, Link}

  defp call(name), do: %{"kind" => "call", "method" => "p.B##{name}()V"}
  defp decision(text), do: %{"kind" => "decision", "condition" => text}

  defp edge({from, to}), do: %{"from" => from, "to" => to}
  defp edge({from, to, guard}), do: %{"from" => from, "to" => to, "guard" => guard}

  defp flow(nodes, edges, more \\ %{}) do
    nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]
    Map.merge(%{"nodes" => nodes, "edges" => Enum.map(edges, &edge/1)}, more)
  end

  # `p.A#run()` with the control flow, whose calls and `others`, which no node
  # makes, go to methods of `p.B`.
  defp input(flow, others \\ []) do
    element = &Element.new(&1, "s", &2, [name: &3, layers: ["java"]] ++ &4)
    artifact = element.("artifact", "app", "app", [])
    package = element.("namespace", "p", "p", parent: artifact.id)
    [a, b] = for n <- ~w(A B), do: element.("unit", "p." <> n, n, parent: package.id)

    attributes = %{"control_flow" => flow}
    run = element.("function", "p.A#run()V", "run()", parent: a.id, attributes: attributes)

    names = for %{"method" => "p.B#" <> name} <- flow["nodes"], do: String.trim(name, "()V")

    called =
      for n <- Enum.uniq(names ++ others),
          do: element.("function", "p.B##{n}()V", n <> "()", parent: b.id)

    links =
      for {m, i} <- Enum.with_index(called), do: Link.new("calls", run.id, m.id, %{"order" => i})

    %SdmapSdk.Output.Input{
      name: "Demo",
      sources: [%{id: "s", type: "jar", mode: :pinned, snapshot: String.duplicate("a", 64)}],
      elements: Enum.sort_by([artifact, package, a, b, run | called], & &1.id),
      links: Enum.sort_by(links, &Link.sort_key/1)
    }
  end

  # A file of the map: its function and arguments.
  defp read(content) do
    [_, function, args] = Regex.run(~r/\ASDMAP_UML\.(\w+)\((.*)\);\n\z/s, "#{content}")
    {function, JSON.decode!("[#{args}]")}
  end

  # The calls of `run()` as the page gets them, each by the name of its method.
  defp calls(input) do
    files = SdmapWebmap.Uml.files(input)
    {"search", [index]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> read()
    names = Map.new(Enum.zip(index["numbers"], Enum.map(index["entries"], &hd/1)))

    elements =
      for {"uml/d/" <> _, content} <- files, {_, [_, d | _]} = read(content), reduce: %{} do
        all -> Map.merge(all, d["elements"])
      end

    [calls] = for {n, %{"calls" => c}} <- elements, names[String.to_integer(n)] == "run()", do: c
    named(calls, names)
  end

  defp named(calls, names) do
    Enum.map(calls, fn
      ["frame", name, parts] -> {name, for([text, on] <- parts, do: {text, named(on, names)})}
      [n | _] when is_integer(n) -> names[n]
      other -> other
    end)
  end

  test "calls stand in the branches and loops that make them, in each that does" do
    nodes = [
      decision("a"),
      call("x"),
      call("y"),
      call("y"),
      %{"kind" => "throw"},
      decision("more"),
      call("z")
    ]

    edges = [
      {0, 1},
      {1, 2, "true"},
      {1, 4, "false"},
      {2, 3},
      {3, 6},
      {4, 5},
      {6, 7, "true"},
      {7, 6},
      {6, 8, "false"}
    ]

    assert calls(input(flow(nodes, edges))) == [
             {"alt",
              [
                {"if a", ["x()", "y()"]},
                {"if not (a)", ["y()", ["ends", "run() ends with an exception", true]]}
              ]},
             {"loop", [{"while more", ["z()"]}]}
           ]
  end

  test "what runs for an exception is a part of its own" do
    regions = [%{"nodes" => [1, 2], "handler" => 3, "exception" => "java.io.IOException"}]
    nodes = [call("x"), call("y"), call("caught"), call("z")]
    edges = [{0, 1}, {1, 2}, {2, 4}, {3, 4}, {4, 5}]

    assert calls(input(flow(nodes, edges, %{"regions" => regions}))) == [
             {"critical",
              [
                {"until an exception", ["x()", "y()"]},
                {"if java.io.IOException is thrown", ["caught()"]}
              ]},
             "z()"
           ]
  end

  test "a call that no node makes stands behind the one before it, without a frame" do
    nodes = [decision("a"), call("x")]
    edges = [{0, 1}, {1, 2, "true"}, {1, 3, "false"}, {2, 3}]

    assert calls(input(flow(nodes, edges), ["other"])) == [
             {"opt", [{"if a", ["x()"]}]},
             "other()"
           ]
  end

  test "says where the branches cannot be told" do
    # Two ways into a loop.
    nodes = [decision("a"), call("x"), call("y")]
    edges = [{0, 1}, {1, 2, "true"}, {1, 3, "false"}, {2, 3}, {3, 2}, {3, 4}]

    assert calls(input(flow(nodes, edges))) == [
             ["note", "in the order of the code, without its branches"],
             "x()",
             "y()"
           ]
  end

  test "the work grows with the branches" do
    input = fn n ->
      nodes = for i <- 1..n, node <- [decision("a#{i}"), call("x#{i}")], do: node

      edges =
        for i <- 1..n,
            edge <- [
              {2 * i - 1, 2 * i, "true"},
              {2 * i - 1, 2 * i + 1, "false"},
              {2 * i, 2 * i + 1}
            ],
            do: edge

      input(flow(nodes, [{0, 1} | edges]))
    end

    modules = [SdmapWebmap.Uml, SdmapUml.Frames, SdmapReach.Blocks, SdmapReach.Order]

    count = fn n ->
      SdmapTest.CallCount.total(modules, fn -> SdmapWebmap.Uml.files(input.(n)) end)
    end

    [once, twice] = for n <- [50, 100], do: count.(n)
    assert twice / once < 2.2
  end
end
