# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.CreationTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapUml.Creation

  doctest SdmapUml.Creation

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
  defp role(%{"kind" => "call", "method" => "H#tags" <> _}), do: {:part, 0, ["tags"]}
  defp role(%{"kind" => "create", "class" => "p.Rec"}), do: {:fields, ["x", "y"]}
  defp role(_node), do: nil

  defp blocks({nodes, edges}), do: Creation.blocks(nodes, edges, &role/1)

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
    assert block.nodes == [1, 2, 3, 4, 5]
    assert block.type == "X"
    assert block.result == "X"
    assert block.copy == false
    assert block.parts == [{:step, 3, 0, "id", [2], nil}, {:step, 4, 0, "name", [], nil}]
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
    assert block.nodes == [6, 7]
    assert block.parts == [{:step, 6, 0, "c", [], nil}]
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

    assert block.parts == [
             {:call, 2},
             {:step, 3, 0, "amount", [], nil},
             {:step, 5, 0, "discount", [4], nil}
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
    assert block.nodes == Enum.to_list(1..7)

    assert block.parts == [
             {:step, 2, 0, "id", [], nil},
             {:step, 6, 0, "status", [3], "isPaid() ? … : …"}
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
    assert block.nodes == Enum.to_list(1..7)

    assert block.parts == [
             {:step, 2, 0, "id", [], nil},
             {:call, 3},
             {:guard, 4, [{"true", [{:step, 6, 0, "coupon", [5], nil}]}, {"false", []}]}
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

    assert [%{type: "p.View", nodes: [1, 2, 3]}] = blocks(flow)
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
    assert block.nodes == [1, 2, 3]
    assert block.type == "p.Rec"

    # A read of a field the diagram leaves out may stand between them.
    {nodes, edges} =
      row([
        %{"kind" => "create", "class" => "p.Rec", "from" => [ref(3), ref(4)]},
        %{"kind" => "read", "class" => "S", "field" => "s"},
        call("S#f(J)J", nil, [param(0)]),
        call("S#g(J)J", nil, [param(1)])
      ])

    assert [%{nodes: [1, 2, 3, 4]}] = Creation.blocks(nodes, edges, &role/1, MapSet.new([2]))
    assert block.parts == [{:step, 1, 0, "x", [2], nil}, {:step, 1, 1, "y", [3], nil}]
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
    assert block.nodes == [1, 2, 3, 4, 5]
    assert block.parts == [{:step, 2, 0, "tags", [], nil}, {:step, 4, nil, "tags", [3, 4], nil}]
  end

  test "a routine that sets attributes of an object it is given names it by its setters" do
    flow =
      row([
        call("B#addTag(Ljava/lang/String;)LB;", param(0), [param(1)]),
        call("B#addTag(Ljava/lang/String;)LB;", param(0), [%{"constant" => "…"}])
      ])

    assert [%{type: "B", result: nil, copy: false}] = blocks(flow)
  end

  test "a copy with one attribute changed is a block of its own" do
    flow = row([call("S#trim(J)J", param(1)), call("X#withName(J)LX;", param(0), [ref(1)])])

    assert [block] = blocks(flow)
    assert block.copy == true
    assert block.type == "X"
    assert block.parts == [{:step, 2, 0, "name", [1], nil}]
  end

  # `b = X.builder().setId(id); for (String t : raw) { if (!t.isBlank())
  # { <body>; b.addTag(element); } } return b.build();`, the nodes that walk the
  # elements sorted out (skipped) as the diagram does.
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

    {nodes, edges, MapSet.new([3, 4, 5, 7])}
  end

  test "a loop that only adds an element to an attribute is its step, with its body" do
    {nodes, edges, skip} = tagging(call("java.lang.String#toLowerCase()LS;", ref(7)))

    assert [block] = Creation.blocks(nodes, edges, &role/1, skip)
    assert block.nodes == Enum.to_list(1..12)

    assert block.parts == [
             {:step, 2, 0, "id", [], nil},
             {:loop, 6, 11, "tags", [{:call, 8}, {:test, 9, "true", "false"}, {:call, 10}]}
           ]
  end

  test "a loop that does anything else splits the block" do
    {nodes, edges, skip} = tagging(call("Log#info(Ljava/lang/String;)V", nil, [ref(7)]), ref(7))

    assert [] = Creation.blocks(nodes, edges, &role/1, skip)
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
      all = Enum.flat_map(blocks, & &1.nodes)
      assert all == Enum.uniq(all)

      for block <- blocks do
        shown = shown(block.parts)

        for i <- block.nodes, not MapSet.member?(shown, i) do
          # What a block leaves out is the build or the start of its
          # object (what a call in it is made on).
          n = Enum.at(nodes, i)
          on = for j <- block.nodes, n = Enum.at(nodes, j), do: [n["on"] | List.wrap(n["from"])]
          assert n["method"] == "B#build()LX;" or ref(i) in List.flatten(on)
        end
      end
    end
  end

  property "each step's value is the argument of its own setter or constructor" do
    check all({nodes, _} = flow <- flows()) do
      for block <- blocks(flow), {:step, i, k, name, calls, _} <- block.parts, k != nil do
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
      {:step, i, _, _, calls, _}, acc ->
        acc |> MapSet.put(i) |> MapSet.union(MapSet.new(calls))

      {:call, i}, acc ->
        MapSet.put(acc, i)

      {:guard, d, branches}, acc ->
        Enum.reduce(branches, MapSet.put(acc, d), &MapSet.union(&2, shown(elem(&1, 1))))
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
