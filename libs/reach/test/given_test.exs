# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.GivenTest do
  # Counts the calls of functions, so nothing else may run beside it.
  use ExUnit.Case, async: false

  alias SdmapReach.{CallTargets, Given, Surely}
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  @this %{"this" => true}
  @table %{"field" => "table", "of" => @this}

  defp class(name, attributes \\ %{}),
    do: Element.new("unit", "s", "x." <> name, name: name, attributes: attributes)

  # A method whose nodes are the calls between the start and the end, one after the other, or
  # with edges of its own.
  defp method(name, nodes, edges \\ nil) do
    [class, short] = String.split(name, "#")
    nodes = [%{"kind" => "initial"} | nodes] ++ [%{"kind" => "final"}]
    edges = edges || for i <- 1..(length(nodes) - 1), do: {i - 1, i, %{}}
    edges = for {from, to, more} <- edges, do: Map.merge(%{"from" => from, "to" => to}, more)
    flow = %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}

    Element.new("function", "s", key(name),
      name: short <> "()",
      parent: class(class).id,
      attributes: %{
        "kind" => if(short == "<init>", do: "constructor", else: "method"),
        "control_flow" => flow
      }
    )
  end

  defp key(name), do: "x.#{name}()V"
  defp call(name, more \\ %{}), do: Map.merge(%{"kind" => "call", "method" => key(name)}, more)

  # if (tested) one(); else other();
  defp branch(name, one, other, given) do
    method(name, [%{"kind" => "decision"}, call(one), call(other)], [
      {0, 1, %{}},
      {1, 2, %{"guard" => "true", "given" => given.("not_in")}},
      {1, 3, %{"guard" => "false", "given" => given.("in")}},
      {2, 4, %{}},
      {3, 4, %{}}
    ])
  end

  defp truth(how), do: %{"tests" => %{"parameter" => 0}, how => [%{"constant" => "0"}]}

  defp calls(from, to), do: Link.new("calls", from.id, to.id)

  # What the methods call, by their names, a variant as the name of its method with a number.
  defp called(elements, links) do
    targets = CallTargets.find(elements, links)
    {_targets, elements, links, of} = CallTargets.apart(targets, elements, links)
    short = fn key -> key |> String.split(["x.", "()V"], trim: true) |> hd() end
    names = Map.new(elements, &{&1.id, short.(&1.key)})
    by_method = of |> Enum.sort() |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))

    name = fn id ->
      case Map.fetch(of, id) do
        {:ok, method} -> "#{names[id]} #{Enum.find_index(by_method[method], &(&1 == id))}"
        :error -> names[id]
      end
    end

    links
    |> Enum.filter(&(&1.type == "calls"))
    |> Enum.group_by(&name.(&1.from), &name.(&1.to))
    |> Map.new(fn {from, to} -> {from, Enum.sort(to)} end)
  end

  # drop() { finish(true); } keep() { finish(false); } ask(b) { finish(b); }
  defp finishing do
    finish = branch("A#finish", "A#remove", "A#close", &truth/1)
    [remove, close] = for name <- ~w(A#remove A#close), do: method(name, [])
    give = &call("A#finish", %{"from" => [&1]})
    drop = method("A#drop", [give.(%{"constant" => "1"})])
    keep = method("A#keep", [give.(%{"constant" => "0"})])
    ask = method("A#ask", [give.(%{"parameter" => 0})])
    links = [calls(finish, remove), calls(finish, close)]
    links = links ++ for m <- [drop, keep, ask], do: calls(m, finish)
    {[class("A"), finish, remove, close, drop, keep, ask], links}
  end

  test "a call does what its constant decides, a call that gives no constant may do all" do
    {elements, links} = finishing()
    found = called(elements, links)

    assert found["A#ask"] == ["A#finish"]
    assert found["A#finish"] == ["A#close", "A#remove"]
    [drop] = found["A#drop"]
    [keep] = found["A#keep"]
    assert found[drop] == ["A#remove"]
    assert found[keep] == ["A#close"]
  end

  test "a question that no constant decides makes no variant" do
    code = %{"field" => "code", "of" => %{"static" => "x.S#PAID"}}
    finish = branch("A#finish", "A#remove", "A#close", &%{truth(&1) | &1 => [code]})
    drop = method("A#drop", [call("A#finish", %{"from" => [%{"constant" => "1"}]})])

    assert called([class("A"), finish, drop], [calls(drop, finish)]) == %{
             "A#drop" => ["A#finish"]
           }
  end

  test "what a variant does is sure, and the code of the caller names it" do
    {elements, links} = finishing()
    given = CallTargets.given(CallTargets.find(elements, links))
    {all, _links, of, conditional} = Given.apart(given, elements, links)

    assert map_size(of) == 2
    refute Enum.any?(links, &Surely.conditional?(conditional, &1))
    variants = for %{id: id} = e when is_map_key(of, id) <- all, do: e.key
    [node] = for %{key: "x.A#drop()V"} = e <- all, n <- nodes(e), n["kind"] == "call", do: n
    assert node["method"] in variants
    # The method itself stays as it is.
    assert for(%{key: "x.A#finish()V"} = e <- all, do: e) == [Enum.at(elements, 1)]
  end

  defp nodes(e), do: e.attributes["control_flow"]["nodes"]

  test "a constant goes on through the methods that hand it on, to each its own" do
    {elements, links} = finishing()
    finish = Enum.at(elements, 1)
    middle = method("A#middle", [call("A#finish", %{"from" => [%{"parameter" => 1}]})])
    give = &call("A#middle", %{"from" => [nil, %{"constant" => &1}]})
    first = method("A#first", [give.("1"), give.("0")])
    more = [calls(middle, finish), calls(first, middle)]
    found = called(elements ++ [middle, first], links ++ more)

    assert [_, _] = found["A#first"]
    ends = for middle <- found["A#first"], finish <- found[middle], do: found[finish]
    assert Enum.sort(ends) == [["A#close"], ["A#remove"]]
  end

  test "what is given to a constructor decides, unless another method writes the field" do
    write =
      &%{"kind" => "write", "class" => "x.W", "field" => "table", "of" => @this, "value" => &1}

    fields = [%{"name" => "table", "access" => ["private"], "annotations" => []}]
    writer = class("W", %{"fields" => fields})
    made = method("W#<init>", [write.(%{"parameter" => 0})])
    given = &%{"tests" => @table, &1 => [%{"constant" => ~s("a")}]}
    save = branch("W#save", "W#one", "W#other", given)
    [one, other] = for name <- ~w(W#one W#other), do: method(name, [])

    new = fn i, text ->
      create = call("W#<init>", %{"kind" => "create", "class" => "x.W"})

      [
        Map.put(create, "from", [%{"constant" => text}]),
        call("W#save", %{"on" => %{"node" => i}})
      ]
    end

    go = method("A#go", new.(1, ~s("a")) ++ new.(3, ~s("b")))
    elements = [writer, class("A"), made, save, one, other, go]
    links = [calls(save, one), calls(save, other), calls(go, made), calls(go, save)]

    found = called(elements, links)
    ends = for "W#save" <> _ = save <- found["A#go"], do: found[save]
    # `"given"` of the first edge is what is no "a".
    assert Enum.sort(ends) == [["W#one"], ["W#other"]]

    set = method("W#set", [write.(%{"parameter" => 0})])
    assert called([set | elements], links)["A#go"] == ["W#<init>", "W#save"]
  end

  test "two constants of an enum differ, two static fields may hold the same" do
    for {access, count} <- [{["enum", "static", "final"], 1}, {["static", "final"], 2}] do
      fields = for name <- ~w(START END), do: %{"name" => name, "access" => access}
      step = class("Step", %{"kind" => "enum", "fields" => fields})
      given = &%{"tests" => %{"parameter" => 0}, &1 => [%{"static" => "x.Step#START"}]}
      finish = branch("A#finish", "A#remove", "A#close", given)
      [remove, close] = for name <- ~w(A#remove A#close), do: method(name, [])
      give = call("A#finish", %{"from" => [%{"static" => "x.Step#END"}]})
      go = method("A#go", [give])
      links = [calls(finish, remove), calls(finish, close), calls(go, finish)]
      found = called([step, class("A"), finish, remove, close, go], links)

      assert [finish] = found["A#go"]
      assert length(found[finish]) == count
    end
  end

  test "a method with more than eight variants stays as it is for the calls beyond" do
    {elements, links} = finishing()
    finish = Enum.at(elements, 1)
    give = &call("A#finish", %{"from" => [%{"constant" => "#{&1}"}]})
    more = for i <- 2..12, do: method("A#go#{i}", [give.(i)])
    found = called(elements ++ more, links ++ Enum.map(more, &calls(&1, finish)))
    callers = ["A#drop", "A#keep" | for(i <- 2..12, do: "A#go#{i}")]

    assert callers |> Enum.flat_map(&found[&1]) |> Enum.count(&(&1 == "A#finish")) == 5
  end

  test "an entry starts the method itself, and not its variants" do
    {elements, links} = finishing()
    finish = Enum.at(elements, 1)
    entry = Link.new("exposes", finish.id, "e")
    targets = CallTargets.find(elements, [entry | links])
    {_, _, links, _} = CallTargets.apart(targets, elements, [entry | links])
    assert for(%{type: "exposes"} = l <- links, do: l.from) == [finish.id]
  end

  test "following n methods that hand on constants, each called by two, grows with n" do
    counts =
      for n <- [100, 200] do
        {elements, links} = chained(n)

        CallCount.total([Given], fn ->
          targets = CallTargets.find(elements, links)
          {_, _, _, of} = CallTargets.apart(targets, elements, links)
          assert map_size(of) == 2 * n
        end)
      end

    [small, large] = counts
    assert large / small < 2.5, inspect(counts)
  end

  # Each of n methods asks for its parameter and hands it on to the next one; the first gets
  # both truth values.
  defp chained(n) do
    [remove, close] = for name <- ~w(A#remove A#close), do: method(name, [])

    chain =
      for i <- 1..n do
        next = if i < n, do: "A#step#{i + 1}", else: "A#close"
        step = branch("A#step#{i}", next, next, &truth/1)
        from = [%{"parameter" => 0}]

        hand_on = &if(&1["kind"] == "call", do: Map.put(&1, "from", from), else: &1)
        update_in(step.attributes["control_flow"]["nodes"], &Enum.map(&1, hand_on))
      end

    give = &call("A#step1", %{"from" => [%{"constant" => &1}]})
    go = method("A#go", [give.("0"), give.("1")])
    pairs = Enum.zip([go | chain], chain ++ [close])
    {[class("A"), remove, close, go | chain], for({one, other} <- pairs, do: calls(one, other))}
  end
end
