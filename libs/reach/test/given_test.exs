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

  test "a lambda does what the call decides that gives it a constant" do
    lambda = branch("A#done", "A#remove", "A#close", &truth/1)
    static = put_in(lambda.attributes["access"], ["static"])
    [remove, close] = for name <- ~w(A#remove A#close), do: method(name, [])
    told = %{"lambda" => true, "receives" => [%{"constant" => "1"}]}

    runs = fn lambda, more ->
      run = method("A#run", [call("A#done", Map.merge(told, more))])
      links = [calls(run, lambda), calls(lambda, remove), calls(lambda, close)]
      found = called([class("A"), lambda, remove, close, run], links)
      found[hd(found["A#run"])]
    end

    assert runs.(static, %{"from" => []}) == ["A#remove"]
    assert runs.(lambda, %{"from" => [@this]}) == ["A#remove"]

    # What it captures comes first, and what a reference without an object gets is its object.
    assert runs.(static, %{"from" => [%{"parameter" => 0}]}) == ["A#close", "A#remove"]
    assert runs.(lambda, %{"from" => []}) == ["A#close", "A#remove"]
    assert runs.(static, %{"from" => [], "receives" => [nil]}) == ["A#close", "A#remove"]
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

  # job(name) { jobs.get(name).run(); }, with "a" and "b" in the map.
  defp picking(of) do
    call = %{"kind" => "call", "method" => "java.lang.Runnable#run()V"}
    picks = %{"tests" => %{"parameter" => 0}, "of" => of}
    runs = for %{"runs" => key} <- of, do: key
    job = method("A#job", [Map.merge(call, %{"handed" => runs, "picks" => picks})])
    handed = &%{calls(job, &1) | attributes: %{"handed" => true}}
    {job, handed}
  end

  test "a constant that a caller gives picks the one that runs, and surely" do
    of =
      for name <- ~w(a b),
          do: %{"is" => %{"constant" => ~s("#{name}")}, "runs" => key("A##{name}")}

    {job, handed} = picking(of)
    [a, b] = for name <- ~w(A#a A#b), do: method(name, [])
    give = &method("A##{&1}", [call("A#job", %{"from" => [&2]})])
    first = give.("first", %{"constant" => ~s("a")})
    none = give.("none", %{"constant" => ~s("c")})
    ask = give.("ask", %{"parameter" => 0})
    links = [handed.(a), handed.(b)] ++ for m <- [first, none, ask], do: calls(m, job)
    elements = [class("A"), job, a, b, first, none, ask]
    found = called(elements, links)

    assert found["A#job"] == ["A#a", "A#b"]
    assert found["A#ask"] == ["A#job"]
    assert [job_a] = found["A#first"]
    assert found[job_a] == ["A#a"]
    # A key that the map does not have may still be there.
    assert [other] = found["A#none"]
    assert found[other] == ["A#a", "A#b"]

    given = CallTargets.given(CallTargets.find(elements, links))
    {all, links, of, conditional} = Given.apart(given, elements, links)

    [link] =
      for %{to: to} = l <- links,
          to == a.id,
          is_map_key(of, l.from),
          map_size(l.attributes) == 0,
          do: l

    refute Surely.conditional?(conditional, link)
    [node] = for %{id: id} = e <- all, id == link.from, n <- nodes(e), n["kind"] == "call", do: n
    assert node == %{"kind" => "call", "method" => key("A#a")}
  end

  test "a method that picks one of many has a variant for each" do
    names = for i <- 1..30, do: "x#{i}"
    of = for name <- names, do: %{"is" => %{"constant" => name}, "runs" => key("A##{name}")}
    {job, handed} = picking(of)
    targets = for name <- names, do: method("A##{name}", [])
    give = &method("A#go_#{&1}", [call("A#job", %{"from" => [%{"constant" => &1}]})])
    callers = Enum.map(names, give)
    links = Enum.map(targets, handed) ++ Enum.map(callers, &calls(&1, job))
    found = called([class("A"), job | targets ++ callers], links)

    for name <- names do
      assert [variant] = found["A#go_#{name}"]
      assert found[variant] == ["A##{name}"]
    end
  end

  # for (H h : all) if (h.takes(x)) h.handle();, with an object of F and one of G.
  defp asking do
    kind = %{"kind" => "interface"}
    on = %{"on" => %{"node" => 1}, "dispatch" => true}
    takes = call("H#takes", Map.put(on, "from", [%{"parameter" => 0}]))
    nodes = [call("L#next"), takes, %{"kind" => "decision"}, call("H#handle", on)]
    when_ = &%{"when" => %{"tests" => %{"node" => 2}, &1 => [%{"constant" => "1"}]}}

    edges = [
      {0, 1, %{}},
      {1, 2, %{}},
      {2, 3, %{}},
      {3, 4, when_.("in")},
      {3, 5, when_.("not_in")},
      {4, 5, %{}}
    ]

    handle = method("A#handle", nodes, edges)
    made = &%{"kind" => "create", "class" => "x." <> &1, "method" => key(&1 <> "#<init>")}
    give = &[made.(&1), call("A#handle", %{"from" => [%{"node" => 1}]})]
    go = method("A#go", give.("F"))
    answers = for c <- ~w(F G), do: takes(c)
    runs = for c <- ~w(F G), do: method(c <> "#handle", [])
    above = for name <- ~w(takes handle), do: method("H#" <> name, [])

    classes = [
      class("A"),
      class("H", kind) | for(c <- ~w(F G), do: class(c, %{"interfaces" => ["x.H"]}))
    ]

    dispatched = for m <- above, do: %{calls(handle, m) | attributes: %{"dispatch" => true}}

    implements =
      for {m, h} <- Enum.zip(answers ++ runs, Enum.flat_map(above, &[&1, &1])),
          do: Link.new("implements", m.id, h.id)

    {classes ++ [handle, go] ++ answers ++ runs ++ above,
     [calls(go, handle)] ++ dispatched ++ implements}
  end

  # boolean takes(Object x) { return x instanceof F; }
  defp takes(class) do
    test =
      &%{
        "tests" => %{"class_of" => %{"parameter" => 0}},
        &1 => [%{"instance_of" => "x." <> class}]
      }

    ways = [
      %{"value" => %{"constant" => "0"}, "when" => [test.("not_in")]},
      %{"value" => %{"constant" => "1"}, "when" => [test.("in")]}
    ]

    method(class <> "#takes", [%{"kind" => "return", "by_way" => ways}])
  end

  test "of objects that say what they take, the one that takes the object runs" do
    {elements, links} = asking()
    found = called(elements, links)
    assert found["A#handle"] == ["H#handle", "H#takes"]
    assert [handle] = found["A#go"] -- ["F#<init>"]
    assert found[handle] == ["F#handle", "H#takes"]
  end

  test "what a variant calls with constants in a branch is not sure" do
    {elements, links} = finishing()
    finish = Enum.at(elements, 1)
    give = call("A#finish", %{"from" => [%{"parameter" => 0}]})
    test = %{"kind" => "decision"}

    edges = [
      {0, 1, %{}},
      {1, 2, %{"guard" => "true"}},
      {1, 3, %{"guard" => "false"}},
      {2, 3, %{}}
    ]

    may = method("A#may", [test, give], edges)
    go = method("A#go", [call("A#may", %{"from" => [%{"constant" => "1"}]})])
    links = [calls(go, may), calls(may, finish) | links]
    given = CallTargets.given(CallTargets.find(elements ++ [may, go], links))
    {_all, links, of, conditional} = Given.apart(given, elements ++ [may, go], links)
    [link] = for %{from: from} = l <- links, of[from] == may.id, do: l
    assert of[link.to] == finish.id
    assert Surely.conditional?(conditional, link)
  end

  test "an entry starts the method itself, and not its variants" do
    {elements, links} = finishing()
    finish = Enum.at(elements, 1)
    entry = Link.new("exposes", finish.id, "e")
    targets = CallTargets.find(elements, [entry | links])
    {_, _, links, _} = CallTargets.apart(targets, elements, [entry | links])
    assert for(%{type: "exposes"} = l <- links, do: l.from) == [finish.id]
  end

  test "n calls that each pick one of two grow with n" do
    counts =
      for n <- [100, 200] do
        of = for name <- ~w(a b), do: %{"is" => %{"constant" => name}, "runs" => key("A##{name}")}
        {job, handed} = picking(of)
        [a, b] = for name <- ~w(A#a A#b), do: method(name, [])
        give = &method("A#go#{&1}", [call("A#job", %{"from" => [%{"constant" => &2}]})])
        callers = for i <- 1..n, do: give.(i, Enum.at(~w(a b), rem(i, 2)))
        links = [handed.(a), handed.(b) | Enum.map(callers, &calls(&1, job))]
        elements = [class("A"), job, a, b | callers]

        CallCount.total([Given], fn ->
          targets = CallTargets.find(elements, links)
          {_, _, _, of} = CallTargets.apart(targets, elements, links)
          assert map_size(of) == 2
        end)
      end

    [small, large] = counts
    assert large / small < 2.5, inspect(counts)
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

  describe "the class of the object" do
    # abstract class Base { void saved() { stored(); } void stored() { publish(); } }, and
    # classes below it with a publish() of their own, or that of another one.
    defp template(names, more \\ []) do
      on_this = &call(&1, %{"dispatch" => true, "this" => true, "on" => @this})
      saved = method("Base#saved", [on_this.("Base#stored")])
      stored = method("Base#stored", [on_this.("Base#publish")])
      abstract = %{method("Base#publish", []) | attributes: %{"access" => ["abstract"]}}
      base = class("Base", %{"kind" => "class", "access" => ["abstract"]})

      below =
        for name <- names do
          [class(name, %{"kind" => "class", "super" => "x.Base"}), method(name <> "#publish", [])]
        end

      inherits =
        for {name, up} <- more, do: class(name, %{"kind" => "class", "super" => "x." <> up})

      runs =
        for name <- names ++ Enum.map(more, &elem(&1, 0)) do
          made = %{"kind" => "create", "class" => "x.#{name}", "method" => key("#{name}#<init>")}
          on = %{"dispatch" => true, "receiver" => "x.#{name}", "on" => %{"node" => 1}}
          method("Run#{name}#run", [made, call("Base#saved", on)])
        end

      dispatched = &Link.new("calls", &1.id, &2.id, %{"dispatch" => true})
      links = [dispatched.(saved, stored), dispatched.(stored, abstract)]
      links = links ++ for m <- runs, do: dispatched.(m, saved)
      links = links ++ for [_, m] <- below, do: Link.new("overrides", m.id, abstract.id)
      classes = for m <- runs, do: %{class("x") | id: m.parent, key: hd(String.split(m.key, "#"))}

      {[base, saved, stored, abstract | classes] ++ List.flatten(below) ++ inherits ++ runs,
       links}
    end

    test "a method of a base class runs what the class of its object overrides" do
      {elements, links} = template(~w(Order Item))
      found = called(elements, links)

      assert [saved] = found["RunOrder#run"]
      assert [stored] = found[saved]
      assert found[stored] == ["Order#publish"]
      assert found["Base#stored"] == ["Base#publish"]
    end

    test "classes that run the same share a variant" do
      {elements, links} = template(~w(Order Item), [{"Special", "Order"}])
      found = called(elements, links)

      assert found["RunSpecial#run"] == found["RunOrder#run"]
      assert found["RunItem#run"] != found["RunOrder#run"]
    end

    test "a callback runs for the class of the entity" do
      {elements, links} = template(~w(Order Item))
      [saved] = for %{key: "x.Base#saved()V"} = m <- elements, do: m

      links =
        links ++ for name <- ~w(Order Item), do: Link.new("intercepts", saved.id, class(name).id)

      targets = CallTargets.find(elements, links)
      {_targets, elements, links, of} = CallTargets.apart(targets, elements, links)
      runs = for %{type: "calls"} = l <- links, into: %{}, do: {l.from, l.to}
      keys = Map.new(elements, &{&1.id, &1.key})

      assert ["x.Item#publish()V", "x.Order#publish()V"] =
               for(%{type: "intercepts", from: from} <- links, do: keys[runs[runs[from]]])
               |> Enum.sort()

      assert saved.id not in for(%{type: "intercepts", from: from} <- links, do: from)
      assert map_size(of) == 4
    end

    test "a lambda of this runs what the class of its object overrides" do
      {[base, saved | rest], links} = template(~w(Order Item))
      on = %{"dispatch" => true, "this" => true, "on" => @this}
      lambda = call("Base#stored", Map.put(on, "lambda", true))

      runs = %{
        "kind" => "call",
        "method" => "java.util.List#forEach()V",
        "from" => [%{"node" => 1}]
      }

      [stored] = for %{key: "x.Base#stored()V"} = m <- rest, do: m
      over = method("Order#stored", [])
      saved = %{method("Base#saved", [lambda, runs]) | id: saved.id}
      links = [Link.new("overrides", over.id, stored.id) | links]
      found = called([base, saved, over | rest], links)

      assert [of_order] = found["RunOrder#run"]
      assert found[of_order] == ["Order#stored"]
      assert [of_item] = found["RunItem#run"]
      assert ["Base#stored " <> _] = found[of_item]
    end

    test "the code does not get to a call that the class does not have" do
      # if (this instanceof Audited) audited(); with a class that is not.
      {elements, links} = template(~w(Order Item))
      audited = class("Audited", %{"kind" => "interface"})
      call = call("Audited#audited", %{"dispatch" => true, "this" => true, "on" => @this})
      [old] = for %{key: "x.Base#saved()V"} = m <- elements, do: m
      saved = %{method("Base#saved", [call]) | id: old.id}
      named = %{method("Audited#audited", []) | attributes: %{"access" => ["abstract"]}}
      runs = method("Order#audited", [])

      order =
        class("Order", %{"kind" => "class", "super" => "x.Base", "interfaces" => ["x.Audited"]})

      rest = for e <- elements, e.key not in ["x.Base#saved()V", "x.Order"], do: e
      dispatched = Link.new("calls", saved.id, named.id, %{"dispatch" => true})
      links = for l <- links, l.from != saved.id, do: l
      links = [dispatched, Link.new("implements", runs.id, named.id) | links]
      found = called([saved, named, runs, audited, order | rest], links)

      assert [of_order] = found["RunOrder#run"]
      assert found[of_order] == ["Order#audited"]
      assert ["Base#saved " <> _ = of_item] = found["RunItem#run"]
      assert found[of_item] == nil
    end

    test "a call on a field runs what the class of the object has there" do
      # abstract class Base { Store store; void saved() { store.put(); } }, where each class
      # below hands a store of its own to super(…).
      {elements, links} = template(~w(Order Item))
      on = %{"dispatch" => true, "on" => %{"field" => "store", "of" => @this}}
      [old] = for %{key: "x.Base#saved()V"} = m <- elements, do: m
      saved = %{method("Base#saved", [call("Store#put", on)]) | id: old.id}
      fields = [%{"name" => "store", "type" => "x.Store"}]
      base = class("Base", %{"kind" => "class", "access" => ["abstract"], "fields" => fields})
      store = class("Store", %{"kind" => "interface"})
      put = %{method("Store#put", []) | attributes: %{"access" => ["abstract"]}}

      stores =
        for name <- ~w(OrderStore ItemStore) do
          above = %{"kind" => "class", "interfaces" => ["x.Store"]}
          [class(name, above), method(name <> "#put", [])]
        end

      injects =
        for name <- ~w(Order Item) do
          point = %{"field" => "store", "beans" => ["x.#{name}Store"]}
          Link.new("injects", class(name).id, store.id, %{"points" => [point]})
        end

      puts = for [_, m] <- stores, do: Link.new("implements", m.id, put.id)
      links = for l <- links, l.from != saved.id, do: l
      dispatched = Link.new("calls", saved.id, put.id, %{"dispatch" => true})
      rest = for e <- elements, e.key not in ["x.Base#saved()V", "x.Base"], do: e
      elements = [saved, base, store, put | rest] ++ List.flatten(stores)
      found = called(elements, [dispatched | links] ++ puts ++ injects)

      assert [of_order] = found["RunOrder#run"]
      assert found[of_order] == ["OrderStore#put"]
      assert [of_item] = found["RunItem#run"]
      assert found[of_item] == ["ItemStore#put"]
    end

    test "a method with too many classes stays as it is, and is named" do
      names = &for(i <- 1..&1, do: "C#{i}")
      {elements, links} = template(names.(64))
      assert CallTargets.given(CallTargets.find(elements, links)).cut == []

      {elements, links} = template(names.(65))
      assert [id] = CallTargets.given(CallTargets.find(elements, links)).cut
      assert id == Enum.find(elements, &(&1.key == "x.Base#saved()V")).id
      found = called(elements, links)
      assert [_] = for(i <- 1..65, found["RunC#{i}#run"] == ["Base#saved"], do: i)
    end

    test "grows with the calls" do
      count = fn n ->
        {elements, links} = template(for i <- 1..n, do: "C#{i}")
        CallCount.total([Given], fn -> CallTargets.find(elements, links) end)
      end

      assert count.(60) < 2.1 * count.(30)
    end
  end
end
