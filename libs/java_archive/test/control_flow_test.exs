# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ControlFlowTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJavaArchive.{ClassFile, Zip}

  # Classes built by javac from test/fixtures/control-flow/src (build.sh).
  @jar Path.expand("fixtures/control-flow/control-flow.jar", __DIR__)
  @golden Path.expand("golden/control-flow.txt", __DIR__)

  defp class(name) do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "io/sdmap/flow/" <> name <> ".class"))
    {:ok, bytes} = Zip.read(jar, entry)
    bytes
  end

  defp flows do
    {:ok, c} = ClassFile.parse(class("Flows"), control_flow: true)
    Map.new(c.methods, &{&1.name, &1.control_flow})
  end

  # The graph as text, one line per node, edge and region.
  defp text(name, flow) do
    nodes =
      flow["nodes"]
      |> Enum.with_index()
      |> Enum.map(fn {n, i} ->
        attrs =
          n
          |> Map.delete("kind")
          |> Enum.sort()
          |> Enum.map_join(" ", fn
            {"from", v} -> "from=#{Enum.map_join(v, ",", &value/1)}"
            {k, v} when k in ["on", "of", "value", "same_as"] -> "#{k}=#{value(v)}"
            {"throws_if", v} -> "throws_if=(#{asked(v)})"
            {k, v} when is_list(v) -> "#{k}=#{Enum.map_join(v, ",", &(&1 || "_"))}"
            {k, v} -> "#{k}=#{v}"
          end)

        "  #{i} #{n["kind"]} #{attrs}"
      end)

    edges =
      for e <- flow["edges"] do
        holds = if e["when"], do: " when #{asked(e["when"])}"
        "  #{e["from"]} -> #{e["to"]} #{e["guard"]}#{holds}"
      end

    regions =
      Enum.map(
        flow["regions"],
        &"  region #{inspect(&1["nodes"])} -> #{&1["handler"]} #{&1["exception"]}"
      )

    ["#{name} truncated=#{flow["truncated"]}" | nodes ++ edges ++ regions]
    |> Enum.map_join("\n", &String.trim_trailing/1)
    |> Kernel.<>("\n")
  end

  # What is asked of a value.
  defp asked(%{"tests" => v, "in" => vs}), do: "#{value(v)} in #{value(%{"one_of" => vs})}"

  defp asked(%{"tests" => v, "not_in" => vs}),
    do: "#{value(v)} not in #{value(%{"one_of" => vs})}"

  # A value of `on`, `from` and `value`, short.
  defp value(nil), do: "_"
  defp value(%{"node" => i}), do: "##{i}"
  defp value(%{"parameter" => i}), do: "p#{i}"
  defp value(%{"this" => true}), do: "this"
  defp value(%{"constant" => c}), do: c
  defp value(%{"static" => s}), do: s
  defp value(%{"field" => f, "of" => of}), do: "#{value(of)}.#{f}"
  defp value(%{"computed" => vs}), do: "computed(#{Enum.map_join(vs, " ", &value/1)})"
  defp value(%{"one_of" => vs}), do: "one_of(#{Enum.map_join(vs, "|", &value/1)})"

  test "matches the golden file" do
    actual =
      flows()
      |> Map.delete("huge")
      |> Enum.sort()
      |> Enum.map_join("\n", fn {name, flow} -> text(name, flow) end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "the control flow changed; run SDMAP_UPDATE_GOLDEN=1 mix test to accept it"
  end

  test "names simple conditions and marks computed ones with their line" do
    flows = flows()
    decision = fn name -> Enum.find(flows[name]["nodes"], &(&1["kind"] == "decision")) end

    assert decision.("find")["condition"] == "owner == null"
    assert decision.("greet")["condition"] == "owner.isNew()"
    assert decision.("count")["condition"] == "i < limit"
    assert decision.("check")["condition"] == "value instanceof Owner"
    assert decision.("kind")["condition"] == "code"
    assert decision.("computed")["condition"] == "((a * b) + 3) % 7 == 0"
    assert decision.("counted")["condition"] == ~S|owner.count("secret-status") > 0|
    # A text appears as Java writes it.
    count = Enum.find(flows["counted"]["nodes"], &((&1["method"] || "") =~ "#count("))
    assert count["arguments"] == [~S("secret-status")]
    assert count["from"] == [%{"constant" => ~S("secret-status")}]
    assert %{"computed" => true, "line" => line} = decision.("arrays")
    assert is_integer(line)
    refute Map.has_key?(decision.("arrays"), "condition")
  end

  describe "what code asks of values" do
    setup do
      {:ok, c} = ClassFile.parse(class("Asks"), control_flow: true)

      holds = fn name ->
        flow = Enum.find(c.methods, &(&1.name == name)).control_flow
        for %{"when" => _} = e <- flow["edges"], do: "#{e["guard"]}: #{asked(e["when"])}"
      end

      nodes = fn name, kind ->
        flow = Enum.find(c.methods, &(&1.name == name)).control_flow
        for %{"kind" => ^kind} = n <- flow["nodes"], do: n
      end

      %{holds: holds, nodes: nodes}
    end

    test "both ways out say what holds after a test for null or a constant", %{holds: holds} do
      open = "one_of(io.sdmap.flow.Asks$State#OPEN)"
      paid = "one_of(io.sdmap.flow.Asks$State#PAID)"

      # `!=` and the constant on the left.
      assert holds.("pay") == ["true: #3 not in #{open}", "false: #3 in #{open}"]
      assert holds.("turned") == ["true: #4 in #{paid}", "false: #4 not in #{paid}"]

      # `found == null || …` jumps where it holds.
      assert holds.("chosen") == [
               "true: one_of(p0|p1) not in one_of(null)",
               "false: one_of(p0|p1) in one_of(null)",
               "true: #4 in one_of(3)",
               "false: #4 not in one_of(3)"
             ]
    end

    test "the value of a field is that of the step that read it", %{holds: holds, nodes: nodes} do
      open = "one_of(io.sdmap.flow.Asks$State#OPEN)"

      assert [%{"of" => %{"parameter" => 0}}, %{"of" => %{"this" => true}}] =
               nodes.("earlier", "read")

      assert holds.("earlier") == [
               "true: p1 in one_of(1)",
               "false: p1 not in one_of(1)",
               "true: #1 in #{open}",
               "false: #1 not in #{open}",
               "true: one_of(#3|io.sdmap.flow.Asks$State#OPEN) in #{open}",
               "false: one_of(#3|io.sdmap.flow.Asks$State#OPEN) not in #{open}"
             ]
    end

    test "nothing is said where the constant or the value is not known", %{holds: holds} do
      # But where it is the same as what another object holds.
      assert holds.("unclear") == ["true: p1 in one_of(#1)"]
    end

    test "a read and a write name the object of the field", %{nodes: nodes} do
      assert [%{"of" => %{"node" => 3}}, %{"of" => %{"node" => 3}, "field" => "next"}] =
               nodes.("turned", "read")

      assert [%{"of" => %{"field" => "next", "of" => %{"node" => 3}}}] = nodes.("turned", "write")
      assert [%{"of" => %{"one_of" => [_, _]}}] = nodes.("chosen", "write")
    end

    test "orElseThrow hands on what the Optional holds, and throws without it", %{nodes: nodes} do
      for name <- ["pay", "turned"] do
        call = Enum.find(nodes.(name, "call"), &is_map_key(&1, "same_as"))
        assert call["method"] =~ "java.util.Optional#orElseThrow("
        assert call["same_as"] == call["on"]

        assert call["throws_if"] == %{"tests" => call["on"], "in" => [%{"constant" => "null"}]}
      end
    end
  end

  test "gives the number, string and class constants of a call" do
    calls = for %{"kind" => "call"} = n <- flows()["constants"]["nodes"], do: n

    assert [[nil, "4"], ["Owner.class", nil], [~S("constant")], ["Owner.class", nil], ["1", "2"]] =
             for(%{"arguments" => a} <- calls, do: a)
  end

  test "writes a string constant as Java does, cut after 200 characters; not printable is …" do
    assert ClassFile.string_literal(~s(say "hi"\n\ttab\\)) == ~S("say \"hi\"\n\ttab\\")
    assert ClassFile.string_literal(<<0x01>>) == ~S("…")
    assert ClassFile.string_literal(<<0xFF>>) == ~S("…")

    long = ClassFile.string_literal(String.duplicate("a", 300))
    assert String.length(long) == 202
    assert String.ends_with?(long, "a…\"")
  end

  test "marks the heads of loops over elements with what they go over" do
    {:ok, c} = ClassFile.parse(class("Loops"), control_flow: true)
    flows = Map.new(c.methods, &{&1.name, &1.control_flow})

    loops = fn name ->
      for %{"kind" => "decision"} = d <- flows[name]["nodes"], do: d["for_each"]
    end

    owner = "io.sdmap.flow.Owner"
    assert loops.("each") == [%{"element" => owner, "variable" => "owner", "over" => "list"}]

    assert loops.("nested") == [
             %{
               "element" => "java.util.Map$Entry",
               "variable" => "entry",
               "over" => "byName.entrySet()"
             },
             %{"element" => owner, "variable" => "other", "over" => "owners"}
           ]

    # By hand, with branches in the body: only the loop's head.
    assert [%{"element" => ^owner, "variable" => "owner", "over" => "list"}, nil, nil] =
             loops.("prune")

    # Elements that are not stored in a variable: no variable, no type.
    assert loops.("legacy") == [%{"over" => "vector"}, %{"over" => "list"}]

    # An array; a counted loop over indices is no loop over elements.
    assert loops.("arrays") == [
             %{"element" => owner, "variable" => "owner", "over" => "all"},
             nil
           ]
  end

  test "keeps branches that only change variables as updates, and names array lengths" do
    {:ok, c} = ClassFile.parse(class("Loops"), control_flow: true)
    flows = Map.new(c.methods, &{&1.name, &1.control_flow})
    kinds = fn name -> for n <- flows[name]["nodes"], do: {n["kind"], n["variables"]} end

    # The body of the counted loop adds up and counts on: one update that
    # loops back to the decision, whose condition names the array's length.
    nodes = flows["arrays"]["nodes"]
    assert Enum.any?(nodes, &(&1["condition"] == "i < counts.length"))
    assert Enum.count(kinds.("arrays"), &(elem(&1, 0) == "update")) == 1
    assert {"update", ["i", "total"]} in kinds.("arrays")

    # A branch that only assigns: its own update before the merge.
    flow = flows["clamp"]
    update = Enum.find_index(flow["nodes"], &(&1["kind"] == "update"))
    assert Enum.at(flow["nodes"], update)["variables"] == ["result"]
    assert %{"guard" => "true"} = Enum.find(flow["edges"], &(&1["to"] == update))

    # A path that has steps of its own, or reaches no decision again, gets none.
    for name <- ["each", "nested", "prune", "legacy"],
        do: refute(Enum.any?(kinds.(name), &(elem(&1, 0) == "update")))
  end

  test "joins flows in merges, loops back, and guards the edges of a decision" do
    flow = flows()["count"]
    merge = Enum.find_index(flow["nodes"], &(&1["kind"] == "merge"))
    assert Enum.count(flow["edges"], &(&1["to"] == merge)) == 2
    guards = for e <- flow["edges"], e["guard"], do: e["guard"]
    assert Enum.sort(guards) == ["false", "true"]
  end

  test "pairs new with its constructor and keeps lambdas as calls" do
    flows = flows()

    assert %{
             "class" => "io.sdmap.flow.NotFound",
             "method" => "io.sdmap.flow.NotFound#<init>(Ljava/lang/String;)V"
           } =
             Enum.find(flows["find"]["nodes"], &(&1["kind"] == "create"))

    assert [%{"lambda" => true, "method" => "io.sdmap.flow.Flows#lambda$later$0" <> _}] =
             Enum.filter(flows["later"]["nodes"], &(&1["kind"] == "call"))
  end

  test "a lambda names what it captures, a method reference the object it is bound to" do
    flows = flows()
    lambda = fn name -> Enum.find(flows[name]["nodes"], &(&1["lambda"] == true)) end

    assert %{"from" => [%{"parameter" => 0}]} = later = lambda.("later")
    refute Map.has_key?(later, "on")

    assert %{"on" => %{"parameter" => 0}} = bound = lambda.("bound")
    refute Map.has_key?(bound, "from") or Map.has_key?(bound, "this")

    assert %{"on" => %{"this" => true}, "this" => true} = lambda.("own")

    unbound = lambda.("unbound")
    refute Map.has_key?(unbound, "on") or Map.has_key?(unbound, "from")
  end

  test "a try round code that is no node protects the return of its value" do
    # try { return ok[c]; } catch (ArrayIndexOutOfBoundsException e) { return false; }
    code = [
      {0, {:get_static, {"com.x.Tokens", "ok", "[Z"}}},
      {3, {:load, 0}},
      {4, :array_load},
      {5, :return},
      {6, {:store, 1}},
      {7, {:const, "0", "I"}},
      {8, :return}
    ]

    regions = fn code, handler ->
      SdmapJavaArchive.ControlFlow.build(code, 9, [handler], [], [])["regions"]
    end

    type = "java.lang.ArrayIndexOutOfBoundsException"
    assert [%{"nodes" => nodes, "handler" => 2}] = regions.(tl(code), {3, 5, 6, type})
    assert nodes == [1]

    # `synchronized` round such code: its handler does nothing but throw again.
    assert regions.(List.replace_at(tl(code), 5, {8, :throw}), {3, 5, 6, nil}) == []
  end

  test "marks calls on this, not on another object of the same class" do
    header = {:call, {"com.x.Report", "header", "(I)V"}, :instance}
    # other.header(1); this.header(2); in an instance method.
    code = [
      {0, {:load, 1}},
      {1, {:const, "1", "I"}},
      {2, header},
      {5, {:load, 0}},
      {6, {:const, "2", "I"}},
      {7, header},
      {10, :return}
    ]

    on_this = fn code, this? ->
      flow = SdmapJavaArchive.ControlFlow.build(code, 11, [], [], [], this?)
      for %{"kind" => "call"} = n <- flow["nodes"], do: Map.get(n, "this", false)
    end

    assert on_this.(code, true) == [false, true]
    # A static method, or one that stores to slot 0, has no `this`.
    assert on_this.(code, false) == [false, false]
    assert on_this.(List.insert_at(code, 0, {0, {:store, 0}}), true) == [false, false]
  end

  test "turns the exception table into regions" do
    flow = flows()["guarded"]
    assert [caught, finally] = flow["regions"]
    assert caught["exception"] == "java.lang.IllegalStateException"
    assert finally["exception"] == "any"
    # The handler of the catch writes no field before it calls log.
    assert Enum.at(flow["nodes"], caught["handler"])["kind"] == "call"
  end

  test "keeps a long method whole and cuts a huge one at 5,000 nodes" do
    assert %{"truncated" => false, "nodes" => [_ | _] = long} = flows()["huge"]
    assert length(long) > 520

    {:ok, huge} = ClassFile.parse(class("Huge"), control_flow: true)
    flow = Enum.find(huge.methods, &(&1.name == "run")).control_flow
    assert flow["truncated"] == true
    assert length(flow["nodes"]) == 5_000
    assert Enum.all?(flow["edges"], &(&1["from"] < 5_000 and &1["to"] < 5_000))
  end

  test "edges and regions point at nodes, in a stable order" do
    for {_name, flow} <- flows() do
      count = length(flow["nodes"])

      assert Enum.all?(
               flow["edges"],
               &(&1["from"] in 0..(count - 1) and &1["to"] in 0..(count - 1))
             )

      assert flow["edges"] ==
               Enum.sort_by(flow["edges"], &{&1["from"], &1["to"], &1["guard"] || ""})

      assert Enum.all?(
               flow["regions"],
               &(&1["handler"] < count and Enum.all?(&1["nodes"], fn n -> n < count end))
             )
    end
  end

  property "never raises on damaged class files" do
    bytes = class("Flows")

    check all(
            pos <- integer(8..(byte_size(bytes) - 1)),
            byte <- integer(0..255),
            max_runs: 300
          ) do
      damaged =
        binary_part(bytes, 0, pos) <>
          <<byte>> <> binary_part(bytes, pos + 1, byte_size(bytes) - pos - 1)

      assert match?({:ok, _}, ClassFile.parse(damaged, control_flow: true)) or
               match?({:error, _}, ClassFile.parse(damaged, control_flow: true))
    end
  end
end
