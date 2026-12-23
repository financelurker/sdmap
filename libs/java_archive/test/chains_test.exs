# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ChainsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Chains
  alias SdmapJavaArchive.Chains.Collectors

  # A technology with one chain class `p.Pipe`, whose operators are named
  # after the type that follows them.
  defmodule Pipes do
    @behaviour Chains

    @impl true
    def role("p.Pipe", "of", _descriptor), do: :start
    def role("p.Pipe", _name, _descriptor), do: :operator
    def role(_class, _name, _descriptor), do: nil

    @impl true
    def elements("p.Pipe"), do: {"many", true}
    def elements("p.One"), do: {"optional", true}
    def elements(_class), do: nil

    @impl true
    def operator(_class, name, given) do
      does =
        for {key, value} <- [{"limit", given.number}, {"error", given.class}],
            value != nil,
            into: %{"does" => name},
            do: {key, value}

      {does, typing(name)}
    end

    defp typing("keep"), do: :keeps
    defp typing("first"), do: {:keeps, "one"}
    defp typing("map"), do: :maps
    defp typing("inner"), do: :inner
    defp typing("batch"), do: {:wraps, "List<", ">"}
    defp typing("list"), do: {:gives, &"List<#{&1},#{&2}>"}
    defp typing("count"), do: {:gives, "long"}
    defp typing("each"), do: :ends
    defp typing(_name), do: :unknown
  end

  @pipe "Lp/Pipe;"

  # The operator `name` on node `on` with the nodes `from` as arguments.
  defp op(name, on, from \\ [], result \\ @pipe) do
    parameters = String.duplicate("Lp/F;", length(from))

    %{"kind" => "call", "method" => "p.Pipe##{name}(#{parameters})#{result}"}
    |> Map.put("on", on && %{"node" => on})
    |> Map.put("from", for(i <- from, do: %{"node" => i}))
  end

  defp source, do: call("p.Store#all()" <> @pipe)
  defp call(key, more \\ %{}), do: Map.merge(%{"kind" => "call", "method" => key}, more)
  defp fun(key, more \\ %{}), do: call(key, Map.put(more, "lambda", true))

  defp straight(nodes) do
    nodes = [%{"kind" => "initial"} | nodes]
    edges = for i <- 1..(length(nodes) - 1)//1, do: %{"from" => i - 1, "to" => i}
    %{"nodes" => nodes, "edges" => edges}
  end

  defp chains(nodes, steps \\ [], methods \\ %{}),
    do: nodes |> straight() |> Chains.of(steps, "x", Pipes, &methods[&1])

  test "operators on each other's results are one chain, with their arguments" do
    nodes = [
      source(),
      fun("p.A#ok()Z"),
      op("keep", 1, [2]),
      fun("p.B#key()Lp/K;"),
      call("p.Order#by(Lp/F;)Lp/F;", %{"from" => [%{"node" => 4}]}),
      op("keep", 3, [5]),
      op("count", 6, [], "J")
    ]

    # What makes the elements is no part of the chain.
    assert [chain] = chains(nodes)

    assert chain == %{
             "layer" => "x",
             "kind" => "chain",
             "nodes" => [2, 3, 4, 5, 6, 7],
             "elements" => "many",
             "later" => true,
             "type" => "p.A",
             "operators" => [
               %{
                 "node" => 3,
                 "nodes" => [2],
                 "does" => "keep",
                 "elements" => "many",
                 "type" => "p.A"
               },
               %{
                 "node" => 6,
                 "nodes" => [4, 5],
                 "does" => "keep",
                 "elements" => "many",
                 "type" => "p.A"
               },
               %{"node" => 7, "does" => "count", "type" => "long"}
             ]
           }
  end

  test "a call that only starts a chain belongs to it, one given a function does not" do
    of = call("p.Pipe#of()" <> @pipe)
    assert [%{"nodes" => [1, 2]}] = chains([of, op("keep", 1)])

    of = call("p.Pipe#of(Lp/F;)" <> @pipe, %{"from" => [%{"node" => 1}]})
    assert [%{"nodes" => [3]}] = chains([fun("p.A#make()Lp/A;"), of, op("keep", 2)])
    assert chains([of]) == []
  end

  test "anything but arguments between two operators ends the chain" do
    nodes = &[source(), op("keep", 1), &1, op("keep", 2)]
    split = [[2], [4]]

    assert for(c <- chains(nodes.(call("p.Log#write()V"))), do: c["nodes"]) == split
    assert for(c <- chains(nodes.(%{"kind" => "merge"})), do: c["nodes"]) == split
    assert [%{"nodes" => [2, 3, 4]}] = chains(nodes.(%{"kind" => "read", "field" => "f"}))

    # An argument that something else uses too was computed on its own.
    used = [
      source(),
      op("keep", 1),
      call("p.Make#it()Lp/F;"),
      op("keep", 2, [3]),
      call("p.Log#write(Lp/F;)V", %{"from" => [%{"node" => 3}]})
    ]

    assert for(c <- chains(used), do: c["nodes"]) == split

    # So does a branch.
    flow = straight([source(), op("keep", 1), op("keep", 2)])
    flow = update_in(flow, ["edges"], &[%{"from" => 0, "to" => 3} | &1])

    assert [%{"nodes" => [2]}, %{"nodes" => [3]}] =
             Chains.of(flow, [], "x", Pipes, fn _ -> nil end)
  end

  test "null checks stand among the arguments, the nodes that walk a loop do not" do
    nodes = [
      %{"kind" => "read", "field" => "items"},
      %{"kind" => "read", "field" => "repo"},
      call("java.util.Objects#requireNonNull(Ljava/lang/Object;)Ljava/lang/Object;"),
      fun("p.Repo#save(Lp/A;)V", %{"on" => %{"field" => "repo"}}),
      op("each", nil, [4], "V")
    ]

    check = %{"kind" => "mechanics", "nodes" => [3]}

    assert [%{"nodes" => [2, 3, 4, 5], "type" => "p.A", "operators" => [each]}] =
             chains(nodes, [check])

    assert each["elements"] == "none"
    assert [%{"nodes" => [4, 5]}] = chains(nodes)

    next = call("java.util.Iterator#next()Ljava/lang/Object;")
    loop = %{"kind" => "iteration", "nodes" => [1]}
    assert [%{"nodes" => [2]}] = chains([next, op("keep", nil, [1])], [loop])
  end

  test "types come from the functions and what they return" do
    methods = %{
      ("p.S#lambda$a$0(Lp/X;Lp/A;)" <> @pipe) => %{
        "access" => ["private", "static"],
        "control_flow" => %{"nodes" => [call("p.S#find()" <> @pipe)]}
      },
      "p.S#find()Lp/Pipe;" => %{"generic_returns" => "p.Pipe<p.B>"},
      "p.B#one()Lp/One;" => %{"generic_returns" => "p.One<p.C>"}
    }

    captured = %{"from" => [%{"parameter" => 0}]}

    assert [%{"type" => "p.A", "operators" => operators}] =
             chains(
               [
                 source(),
                 op("first", 1),
                 fun("p.S#lambda$a$0(Lp/X;Lp/A;)" <> @pipe, captured),
                 op("inner", 2, [3]),
                 fun("p.B#one()Lp/One;"),
                 op("inner", 4, [5]),
                 op("batch", 6),
                 op("other", 7),
                 fun("p.S#lambda$b$1()Lp/D;", %{"from" => [%{"this" => true}]}),
                 op("map", 8, [9], "Lp/One;"),
                 op("list", 10, [], "Ljava/util/List;"),
                 op("keep", 11)
               ],
               [],
               methods
             )

    assert for(o <- operators, do: {o["elements"], o["type"], o["receives"]}) == [
             {"one", "p.A", nil},
             {"many", "p.B", "many"},
             {"many", "p.C", "one"},
             {"many", "List<p.C>", nil},
             {"many", nil, nil},
             {"optional", "p.D", nil},
             {nil, "List<p.D,…>", nil},
             {"many", nil, nil}
           ]
  end

  test "a function of two values does not say what the elements are" do
    assert [chain] = chains([fun("p.S#put(Lp/K;Lp/V;)V"), op("each", nil, [1], "V")])
    refute Map.has_key?(chain, "type")
  end

  test "an operator gets the only constant it is given" do
    given = fn arguments ->
      [%{"operators" => [operator]}] = chains([Map.put(op("keep", nil), "arguments", arguments)])
      Map.take(operator, ["limit", "error"])
    end

    assert given.(["10", nil]) == %{"limit" => 10}
    assert given.([nil, "Late.class"]) == %{"error" => "Late"}
    for other <- [["-1"], ["1.5"], ["1", "2"], [nil]], do: assert(given.(other) == %{})
  end

  test "collectors are known by their class" do
    c = "java.util.stream.Collectors"
    does = &elem(Collectors.collect(&1), 0)["does"]
    assert does.([{c, "toList"}]) == "collect_list"
    assert does.([{c, "counting"}, {c, "groupingBy"}]) == "group_by"
    assert does.([{"p.Mine", "toList"}]) == "collect"
  end
end
