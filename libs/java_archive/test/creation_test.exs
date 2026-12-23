# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.CreationTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJavaArchive.Creation

  # A call of `method` on `on` with arguments `from`, as the control flow
  # of the specification writes it.
  defp call(method, on \\ nil, from \\ []) do
    %{"kind" => "call", "method" => method}
    |> then(&if(on, do: Map.put(&1, "on", on), else: &1))
    |> then(&if(from != [], do: Map.put(&1, "from", from), else: &1))
  end

  defp ref(i), do: %{"node" => i}
  defp param(i), do: %{"parameter" => i}

  # Nodes in a row, each leading to the next.
  defp row(nodes) do
    nodes = [%{"kind" => "initial"} | nodes] ++ [%{"kind" => "final"}]
    edges = for i <- 0..(length(nodes) - 2), do: %{"from" => i, "to" => i + 1}
    {nodes, edges}
  end

  # Setters are named `set<Attribute>`, the call that builds `build`.
  defp role(%{"kind" => "call", "method" => "B#set" <> name}),
    do: {:set, name |> String.split("(") |> hd() |> String.downcase()}

  defp role(%{"kind" => "call", "method" => "B#build" <> _}), do: :build
  defp role(%{"kind" => "call", "method" => "B#addTag" <> _}), do: {:add, "tags"}
  defp role(%{"kind" => "call", "method" => "X#withName" <> _}), do: {:with, "name"}
  defp role(%{"kind" => "call", "method" => "H#tags" <> _}), do: {:part, 0, ["tags"], false}
  defp role(%{"kind" => "create", "class" => "p.Rec"}), do: {:fields, ["x", "y"]}
  defp role(_node), do: nil

  defp blocks({nodes, edges}, steps \\ []),
    do: Creation.of(%{"nodes" => nodes, "edges" => edges}, steps, "java", &role/1)

  test "a builder: each value goes to the step of the setter that takes it" do
    flow =
      row([
        call("X#builder()LB;"),
        call("Order#getId()J", param(0)),
        call("B#setId(J)LB;", ref(1), [ref(2)]),
        call("B#setName(Ljava/lang/String;)LB;", ref(3), [%{"constant" => "…"}]),
        call("B#build()LX;", ref(4))
      ])

    assert [block] = blocks(flow)
    assert block["nodes"] == [1, 2, 3, 4, 5]
    assert block["type"] == "X"
    assert block["result"] == "X"
    refute Map.has_key?(block, "copy")

    assert block["parts"] == [
             %{"node" => 3, "name" => "id", "argument" => 0, "calls" => [2]},
             %{"node" => 4, "name" => "name", "argument" => 0}
           ]
  end

  test "a call whose result goes elsewhere too stays outside and splits the block" do
    flow =
      row([
        call("X#builder()LB;"),
        call("B#setA(J)LB;", ref(1), [param(0)]),
        call("Order#getId()J", param(0)),
        call("B#setB(J)LB;", ref(2), [ref(3)]),
        call("Log#info(J)V", nil, [ref(3)]),
        call("B#setC(J)LB;", ref(4), [param(1)]),
        call("B#build()LX;", ref(6))
      ])

    # Before the call only one step is left; after the log, one step and
    # the build.
    assert [block] = blocks(flow)
    assert block["nodes"] == [6, 7]
    assert block["parts"] == [%{"node" => 6, "name" => "c", "argument" => 0}]
  end

  test "an effect between two lone setters leaves both outside any block" do
    flow =
      row([
        call("X#builder()LB;"),
        call("B#setA(J)LB;", ref(1), [param(0)]),
        call("Repo#save()V", param(1)),
        call("B#setB(J)LB;", ref(2), [param(1)])
      ])

    assert blocks(flow) == []
  end

  test "a call that feeds two steps stands before them" do
    flow =
      row([
        call("X#builder()LB;"),
        call("S#total(LOrder;)J", %{"this" => true}, [param(0)]),
        call("B#setAmount(J)LB;", ref(1), [ref(2)]),
        call("S#discount(J)J", %{"this" => true}, [ref(2)]),
        call("B#setDiscount(J)LB;", ref(3), [ref(4)]),
        call("B#build()LX;", ref(5))
      ])

    assert [block] = blocks(flow)

    assert block["parts"] == [
             %{"call" => 2},
             %{"node" => 3, "name" => "amount", "argument" => 0},
             %{"node" => 5, "name" => "discount", "argument" => 0, "calls" => [4]}
           ]
  end

  test "a ternary gives its condition to the step after it" do
    nodes = [
      %{"kind" => "initial"},
      call("X#builder()LB;"),
      call("B#setId(J)LB;", ref(1), [param(0)]),
      call("Order#isPaid()Z", param(0)),
      %{"kind" => "decision", "condition" => "isPaid()"},
      %{"kind" => "merge"},
      call("B#setStatus(Ljava/lang/String;)LB;", ref(2), [%{"constant" => "…"}]),
      call("B#build()LX;", ref(6)),
      %{"kind" => "final"}
    ]

    edges =
      for {f, t, g} <-
            [{0, 1, nil}, {1, 2, nil}, {2, 3, nil}, {3, 4, nil}, {4, 5, "true"}] ++
              [{4, 5, "false"}, {5, 6, nil}, {6, 7, nil}, {7, 8, nil}],
          do: if(g, do: %{"from" => f, "to" => t, "guard" => g}, else: %{"from" => f, "to" => t})

    assert [block] = blocks({nodes, edges})
    assert block["nodes"] == Enum.to_list(1..7)

    assert block["parts"] == [
             %{"node" => 2, "name" => "id", "argument" => 0},
             %{"node" => 6, "name" => "status", "argument" => 0, "calls" => [3], "chosen_by" => 4}
           ]
  end

  test "a condition whose branch only sets attributes is a guard in the block" do
    nodes = [
      %{"kind" => "initial"},
      call("X#builder()LB;"),
      call("B#setId(J)LB;", ref(1), [param(0)]),
      call("Order#getCoupon()LC;", param(0)),
      %{"kind" => "decision", "condition" => "getCoupon() != null"},
      call("Order#getCoupon()LC;", param(0)),
      call("B#setCoupon(LC;)LB;", ref(2), [ref(5)]),
      %{"kind" => "merge"},
      call("B#build()LX;", %{"one_of" => [ref(2), ref(6)]}),
      %{"kind" => "final"}
    ]

    edges =
      for {f, t, g} <-
            [{0, 1, nil}, {1, 2, nil}, {2, 3, nil}, {3, 4, nil}, {4, 5, "true"}] ++
              [{4, 7, "false"}, {5, 6, nil}, {6, 7, nil}, {7, 8, nil}, {8, 9, nil}],
          do: if(g, do: %{"from" => f, "to" => t, "guard" => g}, else: %{"from" => f, "to" => t})

    assert [block] = blocks({nodes, edges})
    assert block["nodes"] == Enum.to_list(1..7)

    assert block["parts"] == [
             %{"node" => 2, "name" => "id", "argument" => 0},
             %{"call" => 3},
             %{
               "decision" => 4,
               "branches" => [
                 %{
                   "guard" => "true",
                   "parts" => [
                     %{"node" => 6, "name" => "coupon", "argument" => 0, "calls" => [5]}
                   ]
                 },
                 %{"guard" => "false", "parts" => []}
               ]
             }
           ]
  end

  test "two objects created in turn make no block: the code is not reordered" do
    flow =
      row([
        call("X#builder()LB;"),
        call("X#builder()LB;"),
        call("B#setA(J)LB;", ref(1), [param(0)]),
        call("B#setA(J)LB;", ref(2), [param(1)]),
        call("B#setB(J)LB;", ref(3), [param(0)]),
        call("B#setB(J)LB;", ref(4), [param(1)])
      ])

    assert blocks(flow) == []
  end

  test "setters on a new object create it" do
    flow =
      row([
        %{"kind" => "create", "class" => "p.View"},
        call("B#setId(J)V", ref(1), [param(0)]),
        call("B#setName(J)V", ref(1), [%{"constant" => "1"}])
      ])

    assert [%{"type" => "p.View", "nodes" => [1, 2, 3]}] = blocks(flow)
  end

  test "a constructor that stores its arguments sets them, its calls following it" do
    flow =
      row([
        %{"kind" => "create", "class" => "p.Rec", "from" => [ref(2), ref(3)]},
        call("S#f(J)J", nil, [param(0)]),
        call("S#g(J)J", nil, [param(1)]),
        call("Log#info(J)V", nil, [ref(1)])
      ])

    assert [block] = blocks(flow)
    assert block["nodes"] == [1, 2, 3]
    assert block["type"] == "p.Rec"

    # A read of a field may stand between them.
    {nodes, edges} =
      row([
        %{"kind" => "create", "class" => "p.Rec", "from" => [ref(3), ref(4)]},
        %{"kind" => "read", "class" => "S", "field" => "s"},
        call("S#f(J)J", nil, [param(0)]),
        call("S#g(J)J", nil, [param(1)])
      ])

    assert [%{"nodes" => [1, 2, 3, 4]}] = blocks({nodes, edges})

    # One before the block that nothing in it uses stays outside.
    flow =
      row([
        %{"kind" => "read", "class" => "S", "field" => "log"},
        call("X#builder()LB;"),
        call("B#setA(J)LB;", ref(2), [%{"field" => "s", "of" => %{"this" => true}}]),
        call("B#build()LX;", ref(3))
      ])

    assert [%{"nodes" => [2, 3, 4]}] = blocks(flow)

    assert block["parts"] == [
             %{"node" => 1, "name" => "x", "argument" => 0, "calls" => [2]},
             %{"node" => 1, "name" => "y", "argument" => 1, "calls" => [3]}
           ]
  end

  test "a constructor whose argument is computed after something else makes no block" do
    flow =
      row([
        %{"kind" => "create", "class" => "p.Rec", "from" => [ref(3), param(0)]},
        call("Log#info(J)V", nil, [param(0)]),
        call("S#f(J)J", nil, [param(1)])
      ])

    assert blocks(flow) == []
  end

  test "an element added, and a routine that sets part of the object, are steps" do
    flow =
      row([
        call("X#builder()LB;"),
        call("B#addTag(Ljava/lang/String;)LB;", ref(1), [param(0)]),
        call("S#f(J)J", nil, [param(1)]),
        call("H#tags(LB;J)V", nil, [ref(2), ref(3)]),
        call("B#build()LX;", ref(2))
      ])

    assert [block] = blocks(flow)
    assert block["nodes"] == [1, 2, 3, 4, 5]

    assert block["parts"] == [
             %{"node" => 2, "name" => "tags", "argument" => 0, "adds" => true},
             %{"node" => 4, "name" => "tags", "calls" => [3, 4]}
           ]
  end

  test "a routine that sets attributes of an object it is given names it by its setters" do
    flow =
      row([
        call("B#addTag(Ljava/lang/String;)LB;", param(0), [param(1)]),
        call("B#addTag(Ljava/lang/String;)LB;", param(0), [%{"constant" => "…"}])
      ])

    assert [%{"type" => "B"} = block] = blocks(flow)
    refute Map.has_key?(block, "result")
    assert Enum.all?(block["parts"], & &1["adds"])
  end

  test "a copy with one attribute changed is a block of its own" do
    flow = row([call("S#trim(J)J", param(1)), call("X#withName(J)LX;", param(0), [ref(1)])])

    assert [block] = blocks(flow)
    assert block["copy"] == true
    assert block["type"] == "X"
    assert block["parts"] == [%{"node" => 2, "name" => "name", "argument" => 0, "calls" => [1]}]
  end

  # `b = X.builder().setId(id); for (String t : raw) { if (!t.isBlank())
  # { <body>; b.addTag(element); } } return b.build();`, the nodes that walk the
  # elements being a step of their own.
  defp tagging(body, element \\ ref(10)) do
    nodes = [
      %{"kind" => "initial"},
      call("X#builder()LB;"),
      call("B#setId(J)LB;", ref(1), [param(0)]),
      call("java.util.List#iterator()Ljava/util/Iterator;", param(1)),
      %{"kind" => "merge"},
      call("java.util.Iterator#hasNext()Z", ref(3)),
      %{"kind" => "decision", "condition" => "hasNext()", "for_each" => %{"variable" => "t"}},
      call("java.util.Iterator#next()Ljava/lang/Object;", ref(3)),
      call("java.lang.String#isBlank()Z", ref(7)),
      %{"kind" => "decision", "condition" => "!isBlank()"},
      body,
      call("B#addTag(Ljava/lang/String;)LB;", ref(2), [element]),
      call("B#build()LX;", ref(2)),
      %{"kind" => "final"}
    ]

    edges =
      for {f, t, g} <- [
            {0, 1, nil},
            {1, 2, nil},
            {2, 3, nil},
            {3, 4, nil},
            {4, 5, nil},
            {5, 6, nil},
            {6, 7, "true"},
            {6, 12, "false"},
            {7, 8, nil},
            {8, 9, nil},
            {9, 4, "false"},
            {9, 10, "true"},
            {10, 11, nil},
            {11, 4, nil},
            {12, 13, nil}
          ],
          do: if(g, do: %{"from" => f, "to" => t, "guard" => g}, else: %{"from" => f, "to" => t})

    walk = %{"kind" => "iteration", "head" => 6, "nodes" => [3, 4, 5, 6, 7]}
    {{nodes, edges}, [walk]}
  end

  test "a loop that only adds an element to an attribute is its step, with its body" do
    {flow, steps} = tagging(call("java.lang.String#toLowerCase()LS;", ref(7)))

    assert [block] = blocks(flow, steps)
    assert block["nodes"] == Enum.to_list(1..12)

    assert block["parts"] == [
             %{"node" => 2, "name" => "id", "argument" => 0},
             %{
               "head" => 6,
               "node" => 11,
               "name" => "tags",
               "body" => [
                 %{"call" => 8},
                 %{"decision" => 9, "on" => "true", "back" => "false"},
                 %{"call" => 10}
               ]
             }
           ]
  end

  test "a block in the body of a loop leaves out what walks the elements" do
    flow =
      row([
        call("java.util.Iterator#next()Ljava/lang/Object;", param(0)),
        call("X#builder()LB;"),
        call("B#setA(J)LB;", ref(2), [param(1)]),
        call("B#build()LX;", ref(3))
      ])

    walk = %{"kind" => "iteration", "head" => 5, "nodes" => [1, 5]}
    assert [%{"nodes" => [2, 3, 4]}] = blocks(flow, [walk])
  end

  test "a loop that does anything else splits the block" do
    {flow, steps} = tagging(call("Log#info(Ljava/lang/String;)V", nil, [ref(7)]), ref(7))

    assert [] = blocks(flow, steps)
  end

  # Straight flows of calls: builders, setters on them (or on what an
  # earlier setter returned), plain calls, each taking earlier results.
  defp flows do
    gen all(
          kinds <-
            list_of(member_of([:builder, :set, :call, :build, :record, :helper]),
              min_length: 1,
              max_length: 14
            ),
          picks <- list_of(integer(0..20), length: 2 * length(kinds))
        ) do
      picks = List.to_tuple(picks)

      kinds
      |> Enum.with_index(1)
      |> Enum.map(fn {kind, i} -> generated(kind, i, picks) end)
      |> row()
    end
  end

  # Node i of a generated flow; it takes results of the nodes before it.
  defp generated(kind, i, picks) do
    earlier = fn k -> if i > 1, do: ref(1 + rem(elem(picks, 2 * (i - 1) + k), i - 1)) end

    case kind do
      :builder ->
        call("X#builder()LB;")

      :set ->
        call("B#setA(J)LB;", earlier.(0), List.wrap(earlier.(1)))

      :call ->
        call("S#f(J)J", nil, List.wrap(earlier.(0)))

      :build ->
        call("B#build()LX;", earlier.(0))

      :helper ->
        call("H#tags(LB;J)V", nil, Enum.reject([earlier.(0), earlier.(1)], &is_nil/1))

      :record ->
        %{
          "kind" => "create",
          "class" => "p.Rec",
          "from" => [later(i, picks, 0), later(i, picks, 1)]
        }
    end
  end

  # A value of a constructor: a parameter, or the result of one of the
  # next two nodes.
  defp later(i, picks, k) do
    case rem(elem(picks, 2 * (i - 1) + k), 3) do
      0 -> param(k)
      n -> ref(i + n)
    end
  end

  property "nothing in a block vanishes, and no node is in two blocks" do
    check all({nodes, _} = flow <- flows()) do
      blocks = blocks(flow)
      all = Enum.flat_map(blocks, & &1["nodes"])
      assert all == Enum.uniq(all)

      for block <- blocks do
        shown = shown(block["parts"])

        for i <- block["nodes"], not MapSet.member?(shown, i) do
          # What a block leaves out is the build or the start of its
          # object (what a call in it is made on).
          n = Enum.at(nodes, i)

          on =
            for j <- block["nodes"], n = Enum.at(nodes, j), do: [n["on"] | List.wrap(n["from"])]

          assert n["method"] == "B#build()LX;" or ref(i) in List.flatten(on)
        end
      end
    end
  end

  property "each step's value is the argument of its own setter or constructor" do
    check all({nodes, _} = flow <- flows()) do
      for block <- blocks(flow),
          %{"argument" => k, "node" => i, "name" => name} = part <- block["parts"] do
        calls = Map.get(part, "calls", [])

        assert {name, Enum.at(nodes, i)["method"] || Enum.at(nodes, i)["class"]} in [
                 {"a", "B#setA(J)LB;"},
                 {Enum.at(["x", "y"], k), "p.Rec"}
               ]

        value = Enum.at(nodes, i) |> Map.get("from", []) |> Enum.at(k)

        for c <- calls do
          # A call of the step feeds that value, maybe through another
          # call of the step.
          assert feeds?(c, value, nodes, calls)
        end
      end
    end
  end

  defp shown(parts) do
    Enum.reduce(parts, MapSet.new(), fn
      %{"node" => i} = part, acc ->
        acc |> MapSet.put(i) |> MapSet.union(MapSet.new(Map.get(part, "calls", [])))

      %{"call" => i}, acc ->
        MapSet.put(acc, i)
    end)
  end

  defp feeds?(c, value, nodes, calls) do
    value == ref(c) or
      Enum.any?(calls, fn d ->
        d != c and ref(c) in List.wrap(Enum.at(nodes, d)["from"]) and
          feeds?(d, value, nodes, calls)
      end)
  end
end
