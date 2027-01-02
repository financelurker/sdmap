# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapWebmap.ActivityTest do
  use ExUnit.Case, async: false
  import SdmapWebmap.Facts, only: [places: 1]
  use ExUnitProperties

  alias SdmapSdk.Element
  alias SdmapTest.CallCount
  alias SdmapWebmap.Activity
  alias SdmapWebmap.Activity.{Kept, Parallel}

  # `Activity.classes/3`, building one method after another: by file and key.
  defp classes(methods, env, map \\ nil) do
    map = map || fn list, fun -> Enum.map(list, &fun.(&1, env)) end

    for {{file, key}, activity} <- methods |> Activity.classes(env, map) |> Kept.placed(),
        reduce: %{} do
      files -> Map.update(files, file, %{key => activity}, &Map.put(&1, key, activity))
    end
  end

  # `Activity.bean/3` with the activities by their keys.
  defp bean(methods, env, own) do
    {kept, outside} = Activity.bean(methods, env, own)
    {Kept.placed(kept), outside}
  end

  # A bean Svc (number 10, class 1) with a helper (4) and a behaviour (5),
  # a bean Repo (11, class 2) with save() (3), a class Item (6) that is no
  # bean, and a table (7) that the helper reads.
  defp env do
    svc =
      Element.new("unit", "s", "com.x.Svc",
        name: "Svc",
        attributes: %{
          "fields" => [
            %{"name" => "repo", "type" => "com.x.Repo"},
            %{"name" => "count", "type" => "int"},
            %{"name" => "entry", "type" => "java.util.Map$Entry"}
          ]
        }
      )

    repo = Element.new("unit", "s", "com.x.Repo", name: "Repo")
    item = Element.new("unit", "s", "com.x.Item", name: "Item")
    save = Element.new("function", "s", "com.x.Repo#save()V", name: "save()", parent: repo.id)
    helper = Element.new("function", "s", "com.x.Svc#helper()V", name: "helper()", parent: svc.id)
    run = Element.new("function", "s", "com.x.Svc#run()V", name: "run()", parent: svc.id)
    table = Element.new("dataset", "s", "owners", name: "owners")
    bean_svc = Element.new("component", "s", "svc", name: "SvcBean")
    bean_repo = Element.new("component", "s", "repo", name: "RepoBean")

    numbered = [
      {svc, 1},
      {repo, 2},
      {save, 3},
      {helper, 4},
      {run, 5},
      {item, 6},
      {table, 7},
      {bean_svc, 10},
      {bean_repo, 11}
    ]

    elements = Enum.map(numbered, &elem(&1, 0))
    by_key = for(e <- elements, e.type in ["unit", "function"], into: %{}, do: {e.key, e})

    %{
      by_key: by_key,
      fields: Activity.fields(by_key),
      by_id: Map.new(elements, &{&1.id, &1}),
      numbers: Map.new(numbered, fn {e, n} -> {e.id, n} end),
      ids: Map.new(numbered, fn {e, n} -> {n, e.id} end),
      beans: %{1 => 10, 2 => 11},
      behaviours: MapSet.new([run.id]),
      roots: MapSet.new(["com.x"]),
      calls: %{helper.id => [[3, 2, 11]]},
      resources: %{4 => ["owners"]}
    }
  end

  defp method(flow, attributes \\ %{}) do
    Element.new("function", "s", "com.x.Svc#m()V",
      name: "m()",
      attributes: Map.merge(%{"control_flow" => flow}, attributes)
    )
  end

  # A straight flow through these nodes, between an initial and a final node.
  defp straight(nodes) do
    all = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]

    %{
      "nodes" => all,
      "edges" => for(i <- 0..(length(all) - 2), do: %{"from" => i, "to" => i + 1}),
      "regions" => [],
      "truncated" => false
    }
  end

  defp call(key, line), do: %{"kind" => "call", "method" => key, "line" => line}

  test "classes of one name in an activity get their whole names, and other text stays as it is" do
    mark = "\\u0000"
    called = fn name, key -> name <> mark <> name <> mark <> key <> mark end

    two = called.("Tax", "a.Tax") <> ".x() and " <> called.("Tax", "b.Tax")
    told = Activity.told_apart(two <> " and " <> called.("Fee", "b.Fee"))
    assert told == "a.Tax.x() and b.Tax and Fee"
    assert Activity.told_apart(called.("Tax", "a.Tax") <> called.("Tax", "a.Tax")) == "TaxTax"

    # The mark in a text of the code, also next to a name.
    for text <- [mark, "c == #{mark}", mark <> "a" <> mark <> mark, "\\" <> mark] do
      assert Activity.told_apart(text) == text
      assert Activity.told_apart(text <> two) == text <> "a.Tax.x() and b.Tax"
    end
  end

  test "a method without control flow has no activity" do
    assert Activity.build(Element.new("function", "s", "k", attributes: %{}), env(), 10) == nil
  end

  test "leaves out the code behind a call that never returns" do
    [exit, save] = [call("java.lang.System#exit(I)V", 1), call("com.x.Repo#save()V", 2)]
    edges = [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 3}]
    a = Activity.build(method(%{straight([exit, save]) | "edges" => edges}), env(), 10)

    assert Enum.map(a["nodes"], &hd/1) == ["initial", "internal", "final"]
    assert a["edges"] == [[0, 1, nil], [1, 2, nil]]
  end

  test "calls of other beans and of behaviours are actions; helpers and the JDK fold into one step" do
    flow =
      straight([
        call("com.x.Repo#save()V", 1),
        call("com.x.Svc#helper()V", 2),
        call("java.util.List#add(Ljava/lang/Object;)Z", 3),
        call("java.util.HashMap#<init>()V", 4) |> Map.put("constructor", true),
        call("com.x.Svc#run()V", 5),
        call("com.x.Item#size()I", 6)
      ])

    a = Activity.build(method(flow), env(), 10)

    assert a["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             ["action", 1, "RepoBean.save()", 3, [], [], [nil, []]],
             [
               "internal",
               2,
               nil,
               nil,
               [],
               [],
               [
                 ["helper()", "List.add()", "new HashMap()"],
                 ["RepoBean", "owners"],
                 # helper() has no control flow: the map ends there; not
                 # so at the JDK.
                 [
                   ["helper()", nil, [], "no code"],
                   ["List.add()", nil, []],
                   ["new HashMap()", nil, []]
                 ],
                 []
               ]
             ],
             ["action", 5, "run()", 5, [], [], [nil, []]],
             # Item has no size() in the map.
             [
               "internal",
               6,
               nil,
               nil,
               [],
               [],
               [["Item.size()"], [], [["Item.size()", nil, [], "unresolved"]], []]
             ],
             ["final", nil, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil], [3, 4, nil], [4, 5, nil]]
  end

  # env() with an interface Api (20) whose run() (21) Repo (22, a bean's)
  # and Item (23, no bean) implement.
  test "a loop over elements is one loop node, without the calls that walk the elements" do
    each = %{"element" => "java.util.Map$Entry", "variable" => "e", "over" => "entrySet()"}

    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("java.util.Set#iterator()Ljava/util/Iterator;", 3),
        %{"kind" => "merge"},
        call("java.util.Iterator#hasNext()Z", 3),
        %{"kind" => "decision", "condition" => "hasNext()", "for_each" => each, "line" => 3},
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "repo", "line" => 3},
        call("java.util.Iterator#next()Ljava/lang/Object;", 3),
        call("com.x.Repo#save()V", 4),
        %{"kind" => "return", "line" => 5},
        %{"kind" => "final"}
      ],
      "edges" => [
        %{"from" => 0, "to" => 1},
        %{"from" => 1, "to" => 2},
        %{"from" => 2, "to" => 3},
        %{"from" => 3, "to" => 4},
        %{"from" => 4, "to" => 5, "guard" => "true"},
        %{"from" => 4, "to" => 8, "guard" => "false"},
        %{"from" => 5, "to" => 6},
        %{"from" => 6, "to" => 7},
        %{"from" => 7, "to" => 2},
        %{"from" => 8, "to" => 9}
      ],
      "regions" => [],
      "truncated" => false
    }

    steps = %{
      "steps" => [
        %{"layer" => "java", "kind" => "iteration", "head" => 4, "nodes" => [1, 2, 3, 4, 6]}
      ]
    }

    a = Activity.build(method(flow, steps), env(), 10)

    assert a["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             ["loop", 3, "↻ for each Map.Entry e in entrySet()", nil, [], [], nil],
             ["action", 4, "RepoBean.save()", 3, [], [], [nil, []]],
             ["return", 5, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [1, 3, "done"], [2, 1, nil]]

    # Without names from the code: no type, variable or source.
    bare = put_in(flow, ["nodes", Access.at(4), "for_each"], %{})

    assert ["loop", 3, "↻ for each element", nil, [], [], nil] in Activity.build(
             method(bare, steps),
             env(),
             10
           )["nodes"]
  end

  # A lambda body of Svc on `line` that calls Repo.save().
  defp with_lambda(e, name, line) do
    body =
      Element.new("function", "s", "com.x.Svc#" <> name <> "()V",
        name: name <> "()",
        parent: e.by_key["com.x.Svc"].id,
        attributes: %{
          "access" => ["private", "static", "synthetic"],
          "control_flow" => straight([call("com.x.Repo#save()V", line)])
        }
      )

    {%{e | by_key: Map.put(e.by_key, body.key, body), by_id: Map.put(e.by_id, body.id, body)},
     body}
  end

  defp ref(key, line), do: %{"kind" => "call", "method" => key, "lambda" => true, "line" => line}

  # The node with the results of the nodes numbered `nodes` as arguments.
  defp from(node, nodes), do: Map.put(node, "from", for(i <- nodes, do: %{"node" => i}))

  # The null check at node `i` that the compiler adds.
  defp mechanics(i),
    do: %{"steps" => [%{"layer" => "java", "kind" => "mechanics", "nodes" => [i]}]}

  test "lambdas and method references are chips of the call that gets them, after it" do
    {e, body} = with_lambda(env(), "lambda$m$0", 1)
    e = Map.put(e, :files, %{e.by_key["com.x.Repo#save()V"].id => "repofile"})

    flow =
      straight([
        # Optional.map(() -> repo.save())
        ref(body.key, 1),
        call("java.util.Optional#map(Ljava/util/function/Function;)Ljava/util/Optional;", 1)
        |> from([1]),
        # future.thenApply(repo::save): javac reads repo and checks it for null.
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "repo", "line" => 2},
        call("java.util.Objects#requireNonNull(Ljava/lang/Object;)Ljava/lang/Object;", 2),
        ref("com.x.Repo#save()V", 2),
        call(
          "java.util.concurrent.CompletableFuture#thenApply(Ljava/util/function/Function;)Ljava/util/concurrent/CompletableFuture;",
          2
        )
        |> from([5])
      ])

    lambda_key = Activity.key(body, e)

    assert [
             _,
             [
               "internal",
               1,
               nil,
               nil,
               [],
               [],
               [
                 ["Optional.map(λ:1)", "CompletableFuture.thenApply(Repo::save)"],
                 [],
                 [
                   ["Optional.map(λ:1)", ^lambda_key, []],
                   ["CompletableFuture.thenApply(Repo::save)", nil, [], "no code"]
                 ],
                 []
               ]
             ],
             _
           ] = Activity.build(method(flow, mechanics(4)), e, 10)["nodes"]
  end

  test "a lambda stands where the method calls it, and is possible if it is only kept, not if it never runs" do
    {e, body} = with_lambda(env(), "lambda$m$0", 1)

    labels = fn nodes ->
      for [_, _, _, _, _, _, [_, _, steps | _]] <-
            Activity.build(method(straight(nodes)), e, 10)["nodes"],
          [label | _] <- steps,
          do: label
    end

    other = call("java.util.List#clear()V", 2)
    run = Map.put(call(body.key, 3), "on", %{"node" => 1})
    assert labels.([ref(body.key, 1), other, run]) == ["List.clear()", "λ:1"]

    either = %{run | "method" => "java.lang.Runnable#run()V"} |> Map.put("handed", [body.key])
    assert labels.([ref(body.key, 1), other, either]) == ["List.clear()", "Runnable.run()", "λ:1"]

    kept = Map.put(ref(body.key, 1), "kept", true)
    assert labels.([kept, other]) == ["λ:1 (possible)", "List.clear()"]

    add = call("java.util.List#add(Ljava/lang/Object;)Z", 1) |> from([1])
    assert labels.([kept, add]) == ["List.add(λ:1)", "λ:1 (possible)"]

    # Without a link to its code, nothing can run it.
    linked = &Map.put(e, :handed, MapSet.new(&1))
    build = &Activity.build(method(straight([kept, other])), &1, 10)["nodes"]
    from = method(straight([])).id
    assert [_, [_, _, _, _, _, _, [_, _, [chip | _] | _]] | _] = build.(linked.([]))
    assert chip == ["λ:1", nil, []]
    assert build.(linked.([{from, body.id}])) == build.(e)
  end

  test "a function handed to a call is written as its language does, else in a general form" do
    label = fn node ->
      flow = straight([node, from(call("Enum#map/2", 3), [1])])

      [_, ["internal", 3, _, _, _, _, [[text] | _]], _] =
        Activity.build(method(flow), env(), 10)["nodes"]

      text
    end

    reference = ref("My.Rows#row/1", 3)
    assert label.(Map.put(reference, "text", "&Rows.row/1")) == "Enum.map/2(&Rows.row/1)"
    assert label.(ref("My.Rows#row()V", 3)) == "Enum.map/2(Rows::row)"
  end

  # The step `chain` of a language that nobody knows.
  defp chain(nodes, operators, more \\ %{}) do
    %{"layer" => "x", "kind" => "chain", "nodes" => nodes, "elements" => "many"}
    |> Map.put("operators", operators)
    |> Map.merge(more)
  end

  test "a chain of operators is one pipeline, whatever language wrote it" do
    {e, body} = with_lambda(env(), "lambda$m$0", 2)

    flow =
      straight([
        call("lang/list#each/1", 1),
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "limit", "line" => 1},
        ref(body.key, 2),
        call("lang/list#only/2", 2),
        %{"kind" => "call", "method" => "lang/list#x/2", "arguments" => ["7", nil], "line" => 3},
        call("lang/list#all/1", 3)
      ])

    item = %{"elements" => "many", "type" => "com.x.Item"}

    steps =
      chain(
        [1, 2, 3, 4, 5, 6],
        [
          Map.merge(item, %{"node" => 4, "nodes" => [2, 3], "does" => "keep_if"}),
          %{"node" => 5},
          %{"node" => 6, "does" => "collect_list", "type" => "a.List<com.x.Item$Id>"}
        ],
        %{"type" => "com.x.Item", "later" => true}
      )

    inner = %{chain([4], [%{"node" => 4}]) | "layer" => "w"}
    lambda_key = Activity.key(body, e)

    # The inner chain is part of the outer one.
    assert [_, node, _] =
             Activity.build(method(flow, %{"steps" => [steps, inner]}), e, 10)["nodes"]

    assert ["pipeline", 1, "↻ for each Item, as it arrives", nil, ["limit"], [], data] = node

    assert [
             "Item [*]",
             [
               ["keep if", [["lam", "λ:2"]], _, "Item [*]", nil, ^lambda_key, nil, _],
               ["x/2", [["const", "7"]], "", "…", "code", nil, nil, _],
               ["collect into a list", [], "", "List<Item.Id>", nil, nil, nil, _]
             ],
             _effects
           ] = data
  end

  test "a pipeline names the limits and errors of its operators and what they receive" do
    flow = straight([%{"kind" => "create", "class" => "a.Gone", "line" => 1}, call("l#a", 1)])
    price = %{"type" => "a.Price"}

    shown = fn operator, more ->
      steps = [chain([1, 2], [Map.merge(%{"node" => 2, "nodes" => [1]}, operator)], more)]
      nodes = Activity.build(method(flow, %{"steps" => steps}), env(), 10)["nodes"]
      assert [_, ["pipeline", 1, header, nil, [], [], [into, [step], []]], _] = nodes
      {header, into, Enum.take(step, 5) ++ [Enum.at(step, 6)]}
    end

    assert shown.(
             %{"does" => "if_none_instead", "fails" => true, "elements" => "one"},
             Map.merge(price, %{"elements" => "optional", "later" => true})
           ) ==
             {"one Price or none, later", "Price [0..1]",
              ["if none, fail with", [["err", "Gone"]], "", "…", "err", nil]}

    wait = %{"does" => "call_and_wait_at_once", "limit" => 4, "receives" => "many"}

    assert {_, "…",
            ["call and wait, up to 4 at once", _, _, "Price [*]", nil, "receive Price [*]"]} =
             shown.(wait |> Map.merge(price) |> Map.put("elements", "many"), %{})

    for {operator, label} <- [
          {%{"does" => "batch", "limit" => 100}, "group into batches of 100"},
          {%{"does" => "take_first", "limit" => 3}, "take the first 3"},
          {%{"does" => "on_error_return", "error" => "Late"}, "on Late, return"},
          {%{"does" => "on_error_instead"}, "on error, instead"}
        ] do
      assert {"one element", _, [^label | _]} = shown.(operator, %{"elements" => "one"})
    end

    assert {_, _, [_, _, _, "no result" | _]} =
             shown.(%{"does" => "for_each", "elements" => "none"}, %{})
  end

  test "a parallel stream has several elements at once, a publisher in another thread has not" do
    flow = straight([call("l#source", 1), Map.put(call("l#each", 1), "parallel", true)])

    header = fn more ->
      steps = [chain([1, 2], [%{"node" => 2, "does" => "for_each"}], more)]
      nodes = Activity.build(method(flow, %{"steps" => steps}), env(), 10)["nodes"]
      Enum.find_value(nodes, &(match?(["pipeline" | _], &1) && Enum.at(&1, 2)))
    end

    item = %{"elements" => "many", "type" => "a.Item"}
    assert header.(item) == "↻ for each Item · several at once"
    assert header.(Map.put(item, "later", true)) == "↻ for each Item, as it arrives"
  end

  test "a call of another bean among the arguments splits a chain" do
    flow =
      straight([
        call("l#source", 1),
        call("l#first", 1),
        call("com.x.Repo#save()V", 2),
        call("l#second", 3)
      ])

    order = %{"elements" => "optional", "type" => "a.Order"}

    steps = [
      chain([1, 2, 3, 4], [
        Map.merge(order, %{"node" => 2, "does" => "transform"}),
        %{"node" => 4, "nodes" => [3], "does" => "if_none"}
      ])
    ]

    assert [
             _,
             ["pipeline", 1, "↻ for each element", _, _, _, ["…", [["transform with" | _]], _]],
             ["action", 2 | _],
             ["pipeline", 3, "one Order or none", _, _, _, ["Order [0..1]", [last], _]],
             _
           ] = Activity.build(method(flow, %{"steps" => steps}), env(), 10)["nodes"]

    assert ["if none, use", [] | _] = last
  end

  test "a call with a function for an element and one for none is two steps, one for each" do
    flow = straight([call("l#first", 1), call("l#orElse", 1)])

    steps = [
      chain([1, 2], [
        %{"node" => 2, "does" => "for_each", "elements" => "optional"},
        %{"node" => 2, "does" => "if_none", "elements" => "none"}
      ])
    ]

    assert [_, ["pipeline", 1, _, _, _, _, [_, [one, none], _]], _] =
             Activity.build(method(flow, %{"steps" => steps}), env(), 10)["nodes"]

    assert ["for each, do" | _] = one
    assert ["if none, do" | _] = none
  end

  test "a call of the application among the arguments of an operator is named and opens" do
    {e, helper} = with_lambda(env(), "fallback", 2)
    flow = straight([call(helper.key, 1), call("l#other", 1)])
    steps = [chain([1, 2], [%{"node" => 2, "nodes" => [1], "does" => "if_none_instead"}])]

    assert [_, ["pipeline", 1, _, _, _, _, [_, [step], _]], _] =
             Activity.build(method(flow, %{"steps" => steps}), e, 10)["nodes"]

    opens = Activity.key(helper, e)
    assert ["if none, use instead", [["ref", "fallback()"]], _, "…", nil, ^opens | _] = step
  end

  test "creating an anonymous class of the application opens the methods it declares" do
    e = env()

    anon =
      Element.new("unit", "s", "com.x.Svc$1",
        name: "1",
        attributes: %{"interfaces" => ["java.lang.Runnable"]}
      )

    run =
      Element.new("function", "s", "com.x.Svc$1#run()V",
        name: "run()",
        parent: anon.id,
        attributes: %{"control_flow" => straight([call("com.x.Repo#save()V", 2)])}
      )

    init =
      Element.new("function", "s", "com.x.Svc$1#<init>(Lcom/x/Svc;)V",
        parent: anon.id,
        attributes: %{"kind" => "constructor"}
      )

    new = [anon, run, init]

    e =
      %{
        e
        | by_key: Map.merge(e.by_key, Map.new(new, &{&1.key, &1})),
          by_id: Map.merge(e.by_id, Map.new(new, &{&1.id, &1}))
      }
      |> Map.put(:classes, %{anon.id => "c-anon"})

    e = Map.put(e, :anonymous, Activity.anonymous_classes(e.by_key))

    flow = straight([%{"kind" => "create", "class" => "com.x.Svc$1", "line" => 1}])
    label = "new Runnable { run() }"
    opens = ["c-anon", Activity.key(run, e)]

    assert [_, ["internal", 1, nil, nil, [], [], [[^label], [], [[^label, ^opens, []]], []]], _] =
             Activity.build(method(flow), e, 10)["nodes"]
  end

  defp dispatch_env do
    env = env()
    implementing = %{"interfaces" => ["com.x.Api"]}
    repo = %{env.by_key["com.x.Repo"] | attributes: implementing}
    item = %{env.by_key["com.x.Item"] | attributes: implementing}

    api =
      Element.new("unit", "s", "com.x.Api", name: "Api", attributes: %{"kind" => "interface"})

    m = fn class, name, attributes ->
      Element.new("function", "s", class.key <> "#" <> name <> "()V",
        name: name <> "()",
        parent: class.id,
        attributes: attributes
      )
    end

    api_run = m.(api, "run", %{"access" => ["public", "abstract"]})
    repo_run = m.(repo, "run", %{})
    item_run = m.(item, "run", %{})
    added = [{api, 20}, {api_run, 21}, {repo, 2}, {item, 6}, {repo_run, 22}, {item_run, 23}]

    %{
      env
      | by_key: Map.merge(env.by_key, Map.new(added, fn {e, _} -> {e.key, e} end)),
        by_id: Map.merge(env.by_id, Map.new(added, fn {e, _} -> {e.id, e} end)),
        numbers: Map.merge(env.numbers, Map.new(added, fn {e, n} -> {e.id, n} end)),
        ids: Map.merge(env.ids, Map.new(added, fn {e, n} -> {n, e.id} end))
    }
    |> Map.put(:implementations, %{api_run.id => [item_run, repo_run]})
    |> indexed()
  end

  # The env with the dispatch index of its elements and implementations;
  # Repo is a bean.
  defp indexed(env) do
    represents =
      SdmapSdk.Link.new("represents", env.ids[11], env.ids[2])

    index = SdmapReach.Dispatch.index(Map.values(env.by_id), [represents], env.implementations)
    Map.put(env, :dispatch, index)
  end

  # a(); try { b(); c(); } catch (E e) { d(); throw e; } e();
  test "an internal step ends where a try block starts and ends" do
    calls =
      for {name, line} <- Enum.with_index(~w(a b c e d)), do: call("com.y.Z##{name}()V", line)

    flow = straight(calls)

    flow = %{
      flow
      | "nodes" => flow["nodes"] ++ [%{"kind" => "throw"}],
        "edges" =>
          for(
            {f, t} <- [{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 6}, {5, 7}],
            do: %{"from" => f, "to" => t}
          ),
        "regions" => [%{"nodes" => [2, 3], "handler" => 5, "exception" => "com.y.E"}]
    }

    a = Activity.build(method(flow), dispatch_env(), 10)

    assert steps(a) == [["Z.a()"], ["Z.b()", "Z.c()"], ["Z.e()"], ["Z.d()"]]
    assert a["regions"] == [[[2], 4, "E"]]
  end

  # try { a(); } catch (E e) { while (true) { b(); c(); } }
  test "a loop that only an exception leads to is one step" do
    flow = straight(for name <- ~w(a b c), do: call("com.y.Z##{name}()V", 1))
    ways = for {f, t} <- [{0, 1}, {1, 4}, {2, 3}, {3, 2}], do: %{"from" => f, "to" => t}
    region = %{"nodes" => [1], "handler" => 2, "exception" => "com.y.E"}

    a =
      Activity.build(method(%{flow | "edges" => ways, "regions" => [region]}), dispatch_env(), 10)

    assert steps(a) == [["Z.a()"], ["Z.b()", "Z.c()"]]
    assert a["regions"] == [[[1], 2, "E"]]
  end

  # helper() calls h1(), which calls h2() and so on, down to one that
  # calls save() of another bean.
  defp chained(n) do
    e = env()
    [svc] = for {id, 1} <- e.numbers, do: id
    [helper] = for {id, 4} <- e.numbers, do: id

    helpers =
      for i <- 1..n do
        m = Element.new("function", "s", "com.x.Svc#h#{i}()V", name: "h#{i}()", parent: svc)
        {1000 + i, m}
      end

    ids = [helper | Enum.map(helpers, fn {_, m} -> m.id end)]
    called = Enum.map(helpers, fn {i, _} -> [i, 1, 10] end) ++ [[3, 2, 11]]

    %{
      e
      | ids: Map.merge(e.ids, Map.new(helpers, fn {i, m} -> {i, m.id} end)),
        by_id: Map.merge(e.by_id, Map.new(helpers, fn {_, m} -> {m.id, m} end)),
        numbers: Map.merge(e.numbers, Map.new(helpers, fn {i, m} -> {m.id, i} end)),
        resources: %{},
        calls: Map.merge(e.calls, Map.new(Enum.zip(ids, called), fn {id, c} -> {id, [c]} end))
    }
  end

  defp reaches(env) do
    a = Activity.build(method(straight([call("com.x.Svc#helper()V", 1)])), env, 10)
    [names] = for ["internal", _, _, _, _, _, [_, names | _]] <- a["nodes"], do: names
    names
  end

  test "an internal step names what its helpers reach however deep, or says where it stops" do
    assert reaches(chained(1)) == ["RepoBean"]
    assert reaches(chained(12)) == ["RepoBean"]
    assert reaches(chained(400)) == ["RepoBean"]
    assert reaches(chained(600)) == ["… and more: only 500 methods are followed"]
  end

  test "an internal step names what its helpers reach by dispatch, in parallel and in intercepted steps" do
    for {wrap, name} <- [
          {&["alt", "x()", [&1], []], "RepoBean"},
          {&["alt", "x()", [nil, &1], ["a", "b"]], "RepoBean (possible)"},
          {&["frame", "opt", [["part", [&1]]]], "RepoBean"},
          {&["step", [], "x()", [&1], nil], "RepoBean"}
        ] do
      e = chained(2)
      calls = Map.new(e.calls, fn {id, [c]} -> {id, [wrap.(c)]} end)
      assert reaches(%{e | calls: calls}) == [name]
      # Also called directly somewhere, it is sure.
      [helper] = for {id, 4} <- e.numbers, do: id
      sure = Map.update!(calls, helper, &[[3, 2, 11] | &1])
      assert reaches(%{e | calls: sure}) == ["RepoBean"]
    end
  end

  test "the work for what a step reaches grows with its helpers, up to a bound" do
    count = fn n -> CallCount.total(Activity, fn -> reaches(chained(n)) end) end
    assert count.(400) <= 2.2 * count.(200)
    assert count.(4000) <= 1.1 * count.(2000)
  end

  defp steps(a), do: for(["internal", _, _, _, _, _, [names | _]] <- a["nodes"], do: names)

  test "an internal step has all names of what it calls and reaches" do
    for n <- [8, 9, 40] do
      names = for i <- 1..n, do: "a#{i}"
      flow = for name <- names, do: call("com.y.Z##{name}()V", 1)
      assert [calls] = steps(Activity.build(method(straight(flow)), env(), 10))
      assert length(calls) == n

      # A helper that reaches as many tables.
      e = env()
      [helper] = for {id, 4} <- e.numbers, do: id
      table = Element.new("dataset", "s", "t", name: "t")
      tables = for i <- 1..n, do: {100 + i, %{table | id: "t#{i}", name: "t#{i}"}}

      e = %{
        e
        | ids: Map.merge(e.ids, Map.new(tables, fn {i, t} -> {i, t.id} end)),
          by_id: Map.merge(e.by_id, Map.new(tables, fn {_, t} -> {t.id, t} end)),
          numbers: Map.merge(e.numbers, Map.new(tables, fn {i, t} -> {t.id, i} end)),
          resources: %{e.numbers[helper] => for({_, t} <- tables, do: t.name)}
      }

      a = Activity.build(method(straight([call("com.x.Svc#helper()V", 1)])), e, 10)
      assert [reaches] = for(["internal", _, _, _, _, _, [_, names | _]] <- a["nodes"], do: names)
      assert reaches -- ["RepoBean"] == Enum.sort(for {_, t} <- tables, do: t.name)
    end
  end

  # try { a(); } finally { b(); }
  test "a finally block shows once, with a way on for each way in" do
    [a, b] = for {name, line} <- [{"a", 1}, {"b", 2}], do: call("com.y.Z##{name}()V", line)
    ends = for kind <- ["return", "throw", "final"], do: %{"kind" => kind}
    [return, throw, final] = ends

    flow = %{
      "nodes" => [%{"kind" => "initial"}, a, b, return, b, throw, final],
      "edges" =>
        for({f, t} <- [{0, 1}, {1, 2}, {2, 3}, {3, 6}, {4, 5}], do: %{"from" => f, "to" => t}),
      "regions" => [%{"nodes" => [1], "handler" => 4, "exception" => "any"}],
      "cleanups" => [%{"copies" => [[2], [4]]}],
      "truncated" => false
    }

    shown = fn flow ->
      nodes = Activity.build(method(flow), dispatch_env(), 10)["nodes"]
      Enum.count(nodes, &(inspect(&1) =~ "\"Z.b()\", nil"))
    end

    assert shown.(Map.delete(flow, "cleanups")) == 2
    assert shown.(flow) == 1

    guards =
      for [_, _, guard] <- Activity.build(method(flow), dispatch_env(), 10)["edges"], do: guard

    assert "exception" in guards
  end

  test "a dispatched call is a decision with a branch per implementation" do
    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    flow = straight([dispatched, call("java.util.List#clear()V", 8)])
    flow = %{flow | "regions" => [%{"nodes" => [1], "handler" => 2, "exception" => "any"}]}
    a = Activity.build(method(flow), dispatch_env(), 10)

    assert a["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             ["decision", 7, "Api.run()", nil, [], [], false],
             [
               "internal",
               8,
               nil,
               nil,
               [],
               [],
               [["List.clear()"], [], [["List.clear()", nil, []]], []]
             ],
             ["final", nil, nil, nil, [], [], nil],
             [
               "internal",
               7,
               nil,
               nil,
               [],
               [],
               [["Item.run()"], [], [["Item.run()", nil, [], "no code"]], []]
             ],
             ["action", 7, "RepoBean.run()", 22, [], [], [nil, []]],
             ["merge", nil, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [
             [0, 1, nil],
             [1, 4, "Item"],
             [1, 5, "Repo"],
             [2, 3, nil],
             [4, 6, nil],
             [5, 6, nil],
             [6, 2, nil]
           ]

    # The branches stay in the region of the call.
    assert [[[1, 4, 5, 6], 2, "any"]] = a["regions"]

    # Without dispatch, the call stays a call of the interface method.
    plain = Activity.build(method(straight([call("com.x.Api#run()V", 7)])), dispatch_env(), 10)

    assert ["internal", 7, nil, nil, [], [], [["Api.run()"], [], _, []]] =
             Enum.at(plain["nodes"], 1)
  end

  test "a call of code of the application that opens nothing says why the map ends there" do
    env = dispatch_env()
    item_run = env.by_key["com.x.Item#run()V"]
    flowing = %{item_run | attributes: %{"control_flow" => straight([])}}

    env = %{
      env
      | by_key: Map.put(env.by_key, flowing.key, flowing),
        by_id: Map.put(env.by_id, flowing.id, flowing)
    }

    steps = fn env, nodes ->
      a = Activity.build(method(straight(nodes)), env, 10)
      for ["internal", _, _, _, _, _, [_, _, steps, _]] <- a["nodes"], step <- steps, do: step
    end

    # Code without an activity for the page: not opened.
    assert [["Item.run()", nil, [], "not opened"]] = steps.(env, [call("com.x.Item#run()V", 1)])

    # A boundary (effects of its own, no further code) shows its effects.
    boundary =
      Map.put(env, :effects, %{
        all: {{"owners", "sql", "table", "in", nil, nil}},
        by_method: %{flowing.id => places({[0], [0], {[], [], []}})}
      })

    assert [["Item.run()", nil, _effects]] = steps.(boundary, [call("com.x.Item#run()V", 1)])

    # A method inherited from a library type: its code is not in the map,
    # also where the call is dispatched and nothing in the map implements it.
    inherited = %{item_run | attributes: %{"inherited" => ["java.util.AbstractList"]}}

    lib_env = %{
      env
      | by_key: Map.put(env.by_key, inherited.key, inherited),
        by_id: Map.put(env.by_id, inherited.id, inherited)
    }

    dispatched = Map.put(call("com.x.Item#run()V", 1), "dispatch", true)

    for node <- [call("com.x.Item#run()V", 1), dispatched] do
      assert [["Item.run()", nil, [], "unresolved"]] = steps.(lib_env, [node])
    end

    # A library or the JDK is where the map ends as expected.
    assert [["Map.clear()", nil, []]] = steps.(env, [call("java.util.Map#clear()V", 1)])

    # Reflection runs a method that only the run tells.
    invoke =
      "java.lang.reflect.Method#invoke(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;"

    assert [["Method.invoke()", nil, [], "reflection"]] =
             steps.(env, [Map.put(call(invoke, 1), "indirect", true)])

    # A lambda body without its code.
    {env, body} = with_lambda(env, "lambda$m$0", 1)
    body = %{body | attributes: Map.delete(body.attributes, "control_flow")}
    env = %{env | by_key: Map.put(env.by_key, body.key, body)}
    lambda = %{"kind" => "call", "method" => body.key, "lambda" => true}
    a = Activity.build(method(straight([lambda])), env, 10)
    assert ["lambda", nil, nil, nil, [], [], [nil, [], "no code"]] = Enum.at(a["nodes"], 1)
  end

  # The env with a class Task that is no bean, whose run() calls Repo.save().
  defp task_env(env) do
    task = Element.new("unit", "s", "com.x.Task", name: "Task")

    run =
      Element.new("function", "s", "com.x.Task#run()V",
        name: "run()",
        parent: task.id,
        attributes: %{"control_flow" => straight([call("com.x.Repo#save()V", 2)])}
      )

    env = %{
      env
      | by_key: Map.merge(env.by_key, %{task.key => task, run.key => run}),
        by_id: Map.merge(env.by_id, %{task.id => task, run.id => run})
    }

    {Map.put(env, :classes, %{task.id => "c-task"}), run}
  end

  test "the methods of an object handed to code outside the map are steps behind the call" do
    {env, run} = task_env(env())
    execute = call("java.util.concurrent.Executor#execute(Ljava/lang/Runnable;)V", 1)

    flow =
      straight([
        %{"kind" => "create", "class" => "com.x.Task", "line" => 1},
        Map.merge(execute, %{
          "from" => [%{"node" => 1}],
          "handed" => [run.key, "com.x.Gone#run()V"]
        })
      ])

    opens = ["c-task", Activity.key(run, env)]

    assert [_, ["internal", 1, nil, nil, [], [], [_names, [], steps, []]], _] =
             Activity.build(method(flow), env, 10)["nodes"]

    assert steps == [
             ["new Task()", nil, []],
             ["Executor.execute()", nil, []],
             ["Task::run (possible)", opens, []]
           ]
  end

  test "a constructor of the application that causes something is a call that opens it" do
    env = env()
    item = env.by_key["com.x.Item"]
    init = Element.new("function", "s", "com.x.Item#<init>()V", name: "Item()", parent: item.id)

    env = %{
      env
      | by_key: Map.put(env.by_key, init.key, init),
        by_id: Map.put(env.by_id, init.id, init)
    }

    create = %{"kind" => "create", "class" => "com.x.Item", "method" => init.key, "line" => 1}
    build = fn env -> Enum.at(Activity.build(method(straight([create])), env, 10)["nodes"], 1) end

    assert ["create", 1, "new Item", nil, [], [], nil] = build.(env)

    causing =
      Map.put(env, :effects, %{
        all: {{"owners", "sql", "table", "in", nil, nil}},
        by_method: %{init.id => places({[0], [0], {[], [], []}})}
      })

    assert [
             "internal",
             1,
             nil,
             nil,
             [],
             [],
             [["new Item()"], [], [["new Item()", nil, effects]], _]
           ] =
             build.(causing)

    assert [["owners", "sql", "table", "in" | _]] = effects
  end

  test "where advice goes on to what it intercepts, the call opens the methods" do
    {env, run} = task_env(env())
    step = %{"layer" => "spring", "kind" => "proceed", "nodes" => [1]}

    advice =
      method(straight([call("x.Point#proceed()Ljava/lang/Object;", 1)]), %{"steps" => [step]})

    steps = fn intercepted ->
      env = Map.put(env, :aspects, index(%{advice.id => intercepted}))

      [_, ["internal", 1, _, _, _, _, [[label] | _] = internal], _] =
        Activity.build(advice, env, 10)["nodes"]

      {label, internal |> Enum.at(2) |> Enum.drop(1)}
    end

    opens = ["c-task", Activity.key(run, env)]
    assert steps.({[run.id], 1}) == {"Point.proceed() → Task::run", [["Task::run", opens, []]]}

    assert steps.({[run.id], 12}) ==
             {"Point.proceed() → 12 methods",
              [["Task::run (possible)", opens, []], ["… 11 more methods", nil, []]]}

    assert steps.({[], 0}) == {"Point.proceed()", []}
  end

  describe "a call that something intercepts" do
    # The nodes of the method that makes the calls, and the texts at them,
    # where a transaction runs round the methods `to`.
    defp transacted(env, calls, to, attributes \\ %{}) do
      tx = Element.new("component", "s", "tx", name: "tx")
      attributes = Map.merge(%{"phase" => "around", "mechanism" => "proxy"}, attributes)
      links = for m <- to, do: SdmapSdk.Link.new("intercepts", tx.id, m.id, attributes)
      index = SdmapWebmap.Facts.aspects(links, Map.put(env.by_id, tx.id, tx))
      activity = Activity.build(method(straight(calls)), Map.put(env, :aspects, index), 10)

      texts =
        for {node, i} <- Enum.with_index(activity["nodes"]),
            text = Enum.at(node, 7),
            do: {i, text}

      {Enum.map(activity["nodes"], &Enum.take(&1, 3)), texts}
    end

    test "is an action with a text of it, also of a class that is no bean" do
      env = dispatch_env()
      run = env.by_key["com.x.Item#run()V"]
      calls = [call("java.util.List#clear()V", 1), call(run.key, 2), call("a.B#c()V", 3)]

      assert {[_, ["internal", 1, nil], ["action", 2, "Item.run()"], ["internal", 3, nil], _],
              [{2, "also: tx"}]} = transacted(env, calls, [run])

      # Without it, one step with its neighbours.
      assert {[_, ["internal", 1, nil], _], []} = transacted(env, calls, [])
    end

    test "opens the activity in the file of its bean" do
      env = dispatch_env()
      run = env.by_key["com.x.Item#run()V"]
      run = %{run | attributes: %{"control_flow" => straight([])}}
      by_key = Map.put(env.by_key, run.key, run)

      env =
        %{env | by_key: by_key, by_id: Map.put(env.by_id, run.id, run)}
        |> Map.put(:files, %{run.id => "f-item"})
        |> indexed()

      tx = Element.new("component", "s", "tx", name: "tx")
      link = SdmapSdk.Link.new("intercepts", tx.id, run.id, %{"phase" => "around"})

      env =
        Map.put(env, :aspects, SdmapWebmap.Facts.aspects([link], Map.put(env.by_id, tx.id, tx)))

      assert ["action", 1, "Item.run()", _, [], [], ["f-item", []], "also: tx"] =
               Activity.build(method(straight([call(run.key, 1)])), env, 10)["nodes"]
               |> Enum.at(1)
    end

    test "has the text on its branch only, and says if it may not run" do
      env = dispatch_env()
      calls = [Map.put(call("com.x.Api#run()V", 1), "dispatch", true)]
      item_run = env.by_key["com.x.Item#run()V"]

      {nodes, [{i, "also: tx (possible)"}]} =
        transacted(env, calls, [item_run], %{"heuristic" => true})

      assert ["action", 1, "Item.run()"] = Enum.at(nodes, i)
      assert ["action", 1, "RepoBean.run()"] in nodes
    end

    test "has the text at a lambda, which keeps what it does itself" do
      env = dispatch_env()

      body =
        Element.new("function", "s", "com.x.Item#lambda$0()V",
          name: "lambda$0()",
          parent: env.by_key["com.x.Item"].id,
          attributes: %{"access" => ["private", "static", "synthetic"]}
        )

      api_run = env.by_key["com.x.Api#run()V"]

      env =
        %{
          env
          | by_key: Map.put(env.by_key, body.key, body),
            by_id: Map.put(env.by_id, body.id, body),
            implementations: %{api_run.id => [body]}
        }
        |> indexed()

      calls = [Map.put(call(api_run.key, 1), "dispatch", true)]

      for {attributes, label} <- [{%{}, nil}, {%{"proceeds" => "never"}, "(never runs)"}] do
        {nodes, [{i, "also: tx" <> _}]} = transacted(env, calls, [body], attributes)
        assert ["lambda", 1, ^label] = Enum.at(nodes, i)
      end
    end
  end

  defp index(intercepted) do
    [] |> SdmapWebmap.Facts.aspects(%{}) |> Map.put(:intercepted, intercepted)
  end

  test "a method reference handed to a call opens the method that runs" do
    env = dispatch_env()
    [item_run, _repo_run] = env.implementations |> Map.values() |> hd()

    flowing = %{
      item_run
      | attributes: %{"control_flow" => straight([call("com.x.Repo#save()V", 2)])}
    }

    env =
      %{
        env
        | by_key: Map.put(env.by_key, flowing.key, flowing),
          by_id: Map.put(env.by_id, flowing.id, flowing),
          implementations: Map.new(env.implementations, fn {k, _} -> {k, [flowing]} end)
      }
      |> Map.put(:classes, %{flowing.parent => "c-item"})
      |> indexed()

    reference =
      "com.x.Api#run()V" |> call(7) |> Map.put("lambda", true) |> Map.put("dispatch", true)

    opens = ["c-item", Activity.key(flowing, env)]

    nodes = fn receiver ->
      Activity.build(method(straight([reference, receiver])), env, 10)["nodes"]
    end

    # As a chip of the call that gets it.
    execute =
      from(call("java.util.concurrent.Executor#execute(Ljava/lang/Runnable;)V", 7), [1])

    assert [_, ["internal", 7, nil, nil, [], [], [_, [], [[label, ^opens, []]], []]], _] =
             nodes.(execute)

    assert label == "Executor.execute(Api::run)"

    # As an argument in a pipeline.
    for_each = call("java.util.List#forEach(Ljava/util/function/Consumer;)V", 7)

    steps = [
      chain([1, 2], [%{"node" => 2, "nodes" => [1], "does" => "for_each", "elements" => "none"}])
    ]

    flow = straight([reference, for_each])

    assert [_, ["pipeline", 7, _, nil, [], [], [_, [step], []]], _] =
             Activity.build(method(flow, %{"steps" => steps}), env, 10)["nodes"]

    assert ["for each, do", [["ref", "run()"]], "Repo.save()", _, nil, ^opens, nil, []] = step

    # What the list keeps and the call may run: one opens, several do not.
    run = call("java.lang.Runnable#run()V", 7) |> Map.put("lambda", true)
    save = "com.x.Repo#save()V"

    kept = fn handed ->
      flow = straight([run, Map.put(for_each, "handed", handed)])

      assert [_, ["pipeline", 7, _, nil, [], [], [_, [step], _]], _] =
               Activity.build(method(flow, %{"steps" => steps}), env, 10)["nodes"]

      {Enum.at(step, 2), Enum.at(step, 5)}
    end

    assert kept.([flowing.key]) == {"Item::run (possible)", opens}
    assert kept.([flowing.key, save]) == {"Item::run (possible); Repo::save (possible)", nil}
    assert kept.(["com.x.Gone#run()V"]) == {"", nil}
  end

  test "a lambda that implements the called method is a lambda branch" do
    env = dispatch_env()
    svc = env.by_key["com.x.Svc"]
    flow = straight([call("com.x.Repo#run()V", 31)])

    body =
      Element.new("function", "s", "com.x.Svc#lambda$m$0()V",
        name: "lambda$m$0()",
        parent: svc.id,
        attributes: %{"access" => ["private", "static", "synthetic"], "control_flow" => flow}
      )

    env = %{
      env
      | by_key: Map.put(env.by_key, body.key, body),
        by_id: Map.put(env.by_id, body.id, body),
        numbers: Map.put(env.numbers, body.id, 24),
        ids: Map.put(env.ids, 24, body.id),
        implementations: Map.new(env.implementations, fn {k, _} -> {k, [body]} end)
    }

    env = indexed(env)

    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    a = Activity.build(method(straight([dispatched])), env, 10)

    assert Enum.at(a["nodes"], 1) == ["decision", 7, "Api.run()", nil, [], [], false]
    assert [["lambda", 7 | _]] = Enum.filter(a["nodes"], &(hd(&1) == "lambda"))

    assert Enum.any?(a["edges"], &match?([1, _, "Svc λ:31"], &1))
    Enum.filter(a["edges"], &(Enum.at(&1, 0) == 1)) |> then(&[nil | &1])
  end

  test "a dispatched method reference is a decision like a call" do
    reference =
      "com.x.Api#run()V" |> call(7) |> Map.put("lambda", true) |> Map.put("dispatch", true)

    a = Activity.build(method(straight([reference])), dispatch_env(), 10)
    assert Enum.at(a["nodes"], 1) == ["decision", 7, "Api.run()", nil, [], [], false]
    assert ["action", 7, "RepoBean.run()", 22, [], [], [nil, []]] in a["nodes"]
  end

  test "a dispatched call with one implementation is a call of it" do
    env = dispatch_env()
    [_item, repo_run] = env.implementations |> Map.values() |> hd()

    env =
      indexed(%{
        env
        | implementations: Map.new(env.implementations, fn {k, _} -> {k, [repo_run]} end)
      })

    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    a = Activity.build(method(straight([dispatched])), env, 10)
    assert Enum.at(a["nodes"], 1) == ["action", 7, "RepoBean.run()", 22, [], [], [nil, []]]
    refute Enum.any?(a["nodes"], &match?(["decision" | _], &1))
    refute Enum.any?(a["nodes"], &match?(["merge" | _], &1))
  end

  test "a class that inherits the method it runs names the call" do
    env = dispatch_env()
    item = env.by_key["com.x.Item"]
    abstract = %{item | attributes: Map.put(item.attributes, "access", ["public", "abstract"])}
    sub = Element.new("unit", "s", "com.x.Sub", name: "Sub", attributes: %{"super" => item.key})
    [item_run, _repo_run] = env.implementations |> Map.values() |> hd()

    env =
      indexed(%{
        env
        | by_key: Map.merge(env.by_key, %{item.key => abstract, sub.key => sub}),
          by_id: Map.merge(env.by_id, %{item.id => abstract, sub.id => sub}),
          implementations: Map.new(env.implementations, fn {k, _} -> {k, [item_run]} end)
      })

    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    a = Activity.build(method(straight([dispatched])), env, 10)

    assert [
             "internal",
             7,
             nil,
             nil,
             [],
             [],
             [["Sub.run()"], [], [["Sub.run()", nil, [], "no code"]], []]
           ] =
             Enum.at(a["nodes"], 1)

    # A bean that inherits the method: an action of the bean.
    bean = Element.new("component", "s", "sub", name: "SubBean")

    bean_env = %{
      env
      | by_id: Map.put(env.by_id, bean.id, bean),
        numbers: Map.merge(env.numbers, %{sub.id => 30, bean.id => 31}),
        ids: Map.merge(env.ids, %{30 => sub.id, 31 => bean.id}),
        beans: Map.put(env.beans, 30, 31)
    }

    a = Activity.build(method(straight([dispatched])), bean_env, 10)

    assert ["action", 7, "SubBean.run()", 23, [], [], [nil, []]] = Enum.at(a["nodes"], 1)

    # With code in a class that is no bean: the action opens it there.
    flowing = %{item_run | attributes: %{"control_flow" => straight([])}}
    api_run = env.by_key["com.x.Api#run()V"]

    coded =
      indexed(%{
        bean_env
        | by_key: Map.put(bean_env.by_key, flowing.key, flowing),
          by_id: Map.put(bean_env.by_id, flowing.id, flowing),
          implementations: %{api_run.id => [flowing]}
      })

    a =
      Activity.build(
        method(straight([dispatched])),
        Map.put(coded, :classes, %{item.id => "c-item"}),
        10
      )

    assert ["action", 7, "SubBean.run()", 23, [], [], ["c-item", []]] = Enum.at(a["nodes"], 1)

    # Where the method runs other code for objects of Sub (see
    # `SdmapReach.Dispatch.variants/1`): the action opens its activity for Sub,
    # which its class's file holds next to its own.
    varied =
      Map.merge(coded, %{
        classes: %{item.id => "c-item"},
        variants: %{flowing.id => %{sub.id => sub}}
      })

    a = Activity.build(method(straight([dispatched])), varied, 10)

    assert ["action", 7, "SubBean.run()", 23, [], [], ["c-item", [], "23@30"]] =
             Enum.at(a["nodes"], 1)

    assert %{"c-item" => %{"23" => _, "23@30" => _}} =
             classes = classes([flowing], varied)

    # Built by tasks, each method with the same environment, they are the same.
    in_tasks = fn methods, fun ->
      methods
      |> Task.async_stream(&fun.(&1, varied), ordered: true)
      |> Enum.map(fn {:ok, built} -> built end)
    end

    assert classes([flowing], varied, in_tasks) == classes
  end

  test "an abstract method that nothing in the map implements is a call like any other" do
    env = indexed(%{dispatch_env() | implementations: %{}})
    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    a = Activity.build(method(straight([dispatched])), env, 10)

    # No decision: the call is a step that says the map ends there.
    assert ["internal", 7, nil, nil, [], [], [["Api.run()"], [], steps, []]] =
             Enum.at(a["nodes"], 1)

    assert [["Api.run()", nil, [], "no code"]] = steps
    refute Enum.any?(a["nodes"], &match?(["decision" | _], &1))
    refute Enum.any?(a["edges"], &(length(&1) > 3))

    # With effects of its own (a query method of a repository), it is a
    # boundary that shows them.
    api_run = env.by_key["com.x.Api#run()V"]

    boundary =
      Map.put(env, :effects, %{
        all: {{"owners", "sql", "table", "in", nil, nil}},
        by_method: %{api_run.id => places({[0], [0], {[], [], []}})}
      })

    a = Activity.build(method(straight([dispatched])), boundary, 10)

    assert ["internal", 7, nil, nil, [], [], [["Api.run()"], [], [step], _]] =
             Enum.at(a["nodes"], 1)

    assert ["Api.run()", nil, [["owners", "sql", "table", "in", 0]]] = step
  end

  test "a call on a module known only at run time calls the callback it is paired with by name" do
    paired = %{"dispatch" => true, "heuristic" => true, "dynamic" => "analyze/1"}

    flow =
      straight([
        Map.merge(call("SdmapSdk.Analyzer#analyze/1", 4), paired),
        %{"kind" => "call", "dynamic" => "type/0", "line" => 5}
      ])

    a = Activity.build(method(flow), env(), 10)

    # Without a callback, the call names only the function.
    assert ["internal", 4, nil, nil, [], [], [names, [], steps, []]] = Enum.at(a["nodes"], 1)
    assert names == ["Analyzer.analyze/1() (possible)", "?.type/0()"]
    assert [["Analyzer.analyze/1() (possible)" | _], ["?.type/0()" | _]] = steps
  end

  test "a return says what it returns as its language writes it, else in a general form" do
    returned = fn node ->
      flow =
        straight([
          call("a.Config#read()V", 1),
          call("Config#read/2", 2),
          Map.put(node, "kind", "return")
        ])

      [text] =
        for ["return", nil, text | _] <- Activity.build(method(flow), env(), 10)["nodes"],
            do: text

      text
    end

    assert returned.(%{"value" => %{"node" => 2}, "text" => "read(…)"}) == "read(…)"
    assert returned.(%{"value" => %{"node" => 1}}) == "read()"
    # A name with its arity is no call that a reader would write.
    assert returned.(%{"value" => %{"node" => 2}}) == nil
  end

  test "a branch keeps internal steps apart" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("java.util.List#size()I", 1),
        %{"kind" => "decision", "condition" => "isEmpty()", "line" => 2},
        call("java.util.List#clear()V", 3),
        %{"kind" => "decision", "computed" => true, "line" => 4},
        %{"kind" => "final"}
      ],
      "edges" => [
        %{"from" => 0, "to" => 1},
        %{"from" => 1, "to" => 2},
        %{"from" => 2, "to" => 3, "guard" => "true"},
        %{"from" => 2, "to" => 4, "guard" => "false"},
        %{"from" => 3, "to" => 4},
        %{"from" => 4, "to" => 5, "guard" => "true"},
        %{"from" => 4, "to" => 5, "guard" => "false"}
      ],
      "regions" => [],
      "truncated" => true
    }

    a = Activity.build(method(flow), env(), 10)
    kinds = for [k, _, text, _, _, _, extra] <- a["nodes"], do: {k, text, extra}

    assert kinds == [
             {"initial", nil, nil},
             {"internal", nil, [["List.size()"], [], [["List.size()", nil, []]], []]},
             {"decision", "isEmpty()", false},
             {"internal", nil, [["List.clear()"], [], [["List.clear()", nil, []]], []]},
             {"decision", nil, true},
             {"final", nil, nil}
           ]

    assert a["edges"] == [
             [0, 1, nil],
             [1, 2, nil],
             [2, 3, "true"],
             [2, 4, "false"],
             [3, 4, nil],
             [4, 5, "false"],
             [4, 5, "true"]
           ]

    assert a["truncated"] == true
  end

  test "a field is an input of the call made on it, also lines later, not of the node after it" do
    flow =
      straight([
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "label", "line" => 1},
        call("org.lib.Text#trim()V", 1),
        call("com.x.Repo#save()V", 2)
        |> Map.put("on", %{"field" => "label", "of" => %{"this" => true}})
      ])

    a = Activity.build(method(flow), env(), 10)

    assert [_, ["internal", 1, _, _, [], _, _], ["action", 2, _, _, [label], _, _] | _] =
             a["nodes"]

    assert label =~ "label"
  end

  test "reads are inputs of the next node, writes outputs of the one before, other ones stay nodes" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "count", "line" => 1},
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "repo", "line" => 1},
        call("com.x.Repo#save()V", 1),
        %{"kind" => "write", "class" => "com.x.Svc", "field" => "entry", "line" => 2},
        %{"kind" => "decision", "condition" => "ok()", "line" => 3},
        %{"kind" => "write", "class" => "com.x.Svc", "field" => "count", "line" => 4},
        %{"kind" => "return", "line" => 5},
        %{"kind" => "final"}
      ],
      "edges" =>
        for(
          {f, t} <- [{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 5}, {5, 6}, {5, 7}, {6, 7}, {7, 8}],
          do: %{"from" => f, "to" => t}
        ),
      "regions" => [],
      "truncated" => false
    }

    a = Activity.build(method(flow), env(), 10)

    # The read of the injected repo only names whom save() is called on.
    assert a["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             [
               "action",
               1,
               "RepoBean.save()",
               3,
               ["count : int"],
               ["entry : Map.Entry"],
               [nil, []]
             ],
             ["decision", 3, "ok()", nil, [], [], false],
             ["object", nil, "count : int", nil, [], [], "out"],
             ["return", 5, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil], [2, 4, nil], [3, 4, nil]]
  end

  test "regions name the nodes they became, lambdas and creations are their own nodes" do
    {env, body} = with_lambda(env(), "lambda$m$0", 3)

    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("java.util.List#size()I", 1),
        call("java.util.List#clear()V", 2),
        ref(body.key, 3),
        %{"kind" => "create", "class" => "com.x.Item", "line" => 4},
        %{"kind" => "create", "class" => "java.lang.StringBuilder", "line" => 5},
        %{"kind" => "throw", "line" => 6},
        %{"kind" => "final"}
      ],
      "edges" =>
        for(
          {f, t} <- [{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 5}, {5, 7}],
          do: %{"from" => f, "to" => t}
        ),
      "regions" => [
        %{"nodes" => [1, 2, 3], "handler" => 6, "exception" => "java.io.IOException"},
        %{"nodes" => [4], "handler" => 6, "exception" => "any"}
      ],
      "truncated" => false
    }

    a =
      Activity.build(
        method(flow, %{"parameters" => ["java.util.Map$Entry", "int"], "returns" => "com.x.Item"}),
        env,
        10
      )

    assert for([k, _, text | _] <- a["nodes"], do: {k, text}) == [
             {"initial", nil},
             {"internal", nil},
             {"lambda", nil},
             {"create", "new Item"},
             {"internal", nil},
             {"throw", nil},
             {"final", nil}
           ]

    assert a["regions"] == [[[1, 2], 5, "IOException"], [[3], 5, "any"]]
    assert a["params"] == ["Map.Entry", "int"]
    assert a["result"] == "Item"
  end

  test "a function that is known by its arity shows its parameters by name" do
    attributes = %{
      "name" => "place",
      "arity" => 2,
      "parameter_names" => ["order", "opts"],
      "parameters" => ["Shop.Sales.Order.t()", "keyword()"],
      "returns" => "{:ok, Shop.Sales.Order.t()}"
    }

    a = Activity.build(method(straight([]), attributes), env(), 10)
    assert a["params"] == ["order: Order.t()", "opts: keyword()"]
    assert a["result"] == "{:ok, Order.t()}"

    untyped = Map.drop(attributes, ["parameters", "returns"])
    assert Activity.build(method(straight([]), untyped), env(), 10)["params"] == ["order", "opts"]
  end

  test "a handler that catches several exceptions in the same nodes is one region, in Java's order" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("java.util.List#size()I", 1),
        %{"kind" => "throw", "line" => 2},
        %{"kind" => "throw", "line" => 3},
        %{"kind" => "final"}
      ],
      "edges" => for({f, t} <- [{0, 1}, {1, 4}], do: %{"from" => f, "to" => t}),
      "regions" => [
        %{"nodes" => [1], "handler" => 2, "exception" => "java.lang.IllegalStateException"},
        %{"nodes" => [1], "handler" => 2, "exception" => "java.lang.IllegalArgumentException"},
        %{"nodes" => [1], "handler" => 3, "exception" => "java.lang.RuntimeException"},
        %{"nodes" => [1], "handler" => 3, "exception" => "any"},
        %{"nodes" => [1, 2], "handler" => 3, "exception" => "java.lang.Error"}
      ],
      "truncated" => false
    }

    a = Activity.build(method(flow), env(), 10)

    assert a["regions"] == [
             [[1], 2, "IllegalArgumentException | IllegalStateException"],
             [[1], 3, "any"],
             [[1, 2], 3, "Error"]
           ]
  end

  test "names of classes of the map's own code that the output hides stay out" do
    flow =
      straight([
        call("com.x.secret.Vault#open()V", 1),
        %{"kind" => "decision", "condition" => "ready()", "line" => 1},
        %{"kind" => "create", "class" => "com.x.secret.Key", "line" => 2},
        %{"kind" => "read", "class" => "com.x.secret.Vault", "field" => "pin", "line" => 3},
        call("org.lib.Tool#use()V", 4)
      ])

    a = Activity.build(method(flow), env(), 10)
    texts = for [_, _, text, _, ins, outs, extra] <- a["nodes"], do: {text, ins, outs, extra}
    assert {nil, [], [], [["…"], [], [["…", nil, [], "unresolved"]], []]} in texts

    assert {nil, [], [], [["…", "Tool.use()"], [], [["…", nil, []], ["Tool.use()", nil, []]], []]} in texts

    refute inspect(a) =~ "Vault"
    refute inspect(a) =~ "Key"
    refute inspect(a) =~ "pin"
  end

  test "a bean's file holds the activities its behaviours reach through helpers and lambdas" do
    e = env()
    flow = fn nodes -> %{"control_flow" => straight(nodes)} end
    svc = e.by_key["com.x.Svc"]

    # run() calls helper() and a lambda; helper() calls deep(), which calls
    # helper() again; the lambda's body calls the other bean.
    deep =
      Element.new("function", "s", "com.x.Svc#deep()V",
        name: "deep()",
        parent: svc.id,
        attributes: flow.([call("com.x.Svc#helper()V", 20)])
      )

    lambda =
      Element.new("function", "s", "com.x.Svc#lambda$run$0()V",
        name: "lambda$run$0()",
        parent: svc.id,
        attributes: Map.put(flow.([call("com.x.Repo#save()V", 30)]), "access", ["synthetic"])
      )

    helper = %{
      e.by_key["com.x.Svc#helper()V"]
      | attributes: flow.([call("com.x.Svc#deep()V", 10)])
    }

    run = %{
      e.by_key["com.x.Svc#run()V"]
      | attributes:
          flow.([
            call("com.x.Svc#helper()V", 1),
            %{"kind" => "call", "method" => lambda.key, "lambda" => true, "line" => 2},
            call("com.x.Repo#save()V", 3)
          ])
    }

    e =
      Enum.reduce([deep, lambda, helper, run], e, fn m, e ->
        %{
          e
          | by_key: Map.put(e.by_key, m.key, m),
            by_id: Map.put(e.by_id, m.id, m)
        }
      end)
      |> Map.put(:files, %{e.ids[3] => "repofile"})

    {all, _} = bean([run], e, 10)
    deep_key = Activity.key(deep, e)
    lambda_key = Activity.key(lambda, e)
    assert deep_key =~ ~r/^~[0-9a-f]{12}$/
    assert Enum.sort(Map.keys(all)) == Enum.sort(["5", "4", deep_key, lambda_key])

    assert [
             _,
             ["internal", 1, _, _, _, _, [["helper()"], _, [["helper()", "4", []]], []]],
             lambda_node,
             save,
             _
           ] =
             all["5"]["nodes"]

    assert lambda_node == ["lambda", 2, nil, nil, [], [], [lambda_key, []]]
    assert save == ["action", 3, "RepoBean.save()", 3, [], [], ["repofile", []]]

    assert [_, ["internal", 10, _, _, _, _, [_, _, [["Svc.deep()", ^deep_key, []]], []]], _] =
             all["4"]["nodes"]

    assert [_, ["internal", 20, _, _, _, _, [_, _, [["helper()", "4", []]], []]], _] =
             all[deep_key]["nodes"]

    assert [_, ["action", 30, "RepoBean.save()", 3, [], [], ["repofile", []]], _] =
             all[lambda_key]["nodes"]

    # The same in any order, and without a bean no helpers.
    assert elem(bean([run, run], e, 10), 0) == all
    assert Map.keys(elem(bean([run], e, nil), 0)) == ["5"]
  end

  test "method references are calls of the methods they name; lambda bodies always open" do
    e = env()
    svc = e.by_key["com.x.Svc"]
    save = e.by_key["com.x.Repo#save()V"]

    body =
      Element.new("function", "s", "com.x.Svc#lambda$run$0()V",
        name: "lambda$run$0()",
        parent: svc.id,
        attributes: %{
          "access" => ["private", "static", "synthetic"],
          "control_flow" => straight([call("org.lib.Kafka#send()V", 9)])
        }
      )

    e =
      %{
        e
        | by_key: Map.put(e.by_key, body.key, body),
          by_id: Map.put(e.by_id, body.id, body)
      }
      |> Map.put(:effects, %{
        all: {{"orders", "kafka", "channel", "out", nil, nil}},
        by_method: %{body.id => places({[0], [0], {[], [], []}})}
      })
      |> Map.put(:files, %{save.id => "repofile"})

    ref = fn key, line ->
      %{"kind" => "call", "method" => key, "lambda" => true, "line" => line}
    end

    flow =
      straight([
        # this::helper, repo::save, this::run (a behaviour), String::trim
        ref.("com.x.Svc#helper()V", 1),
        ref.("com.x.Repo#save()V", 2),
        ref.("com.x.Svc#run()V", 3),
        ref.("java.lang.String#trim()Ljava/lang/String;", 4),
        # A lambda whose body sends a message still opens.
        ref.(body.key, 5)
      ])

    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}
    {all, _} = bean([run], e, 10)
    body_key = Activity.key(body, e)
    assert Map.has_key?(all, body_key)

    assert [
             _,
             ["internal", 1, nil, nil, [], [], [["helper()"], ["RepoBean", "owners"], _, []]],
             ["action", 2, "RepoBean.save()", 3, [], [], ["repofile", []]],
             ["action", 3, "run()", 5, [], [], [nil, []]],
             ["internal", 4, nil, nil, [], [], [["String.trim()"], [], _, []]],
             [
               "lambda",
               5,
               nil,
               nil,
               [],
               [],
               [^body_key, [["orders", "kafka", "channel", "out", 0]]]
             ],
             _
           ] = all["5"]["nodes"]
  end

  test "the same gRPC method in several namespaces is one effect" do
    e = env()
    svc = e.by_key["com.x.Svc"]

    ops =
      for namespace <- ["shop", "shop-eu"] do
        Element.new("operation", "s", "grpc #{namespace} g.Pricing/GetQuote",
          name: "g.Pricing/GetQuote",
          attributes: %{
            "contract" => %{"technology" => "grpc", "namespace" => namespace},
            "short_name" => "Pricing/GetQuote"
          }
        )
      end

    remote =
      Element.new("function", "s", "com.x.Svc#remote()V",
        name: "remote()",
        parent: svc.id,
        attributes: %{"control_flow" => straight([])}
      )

    by_id = Map.merge(e.by_id, Map.new([remote | ops], &{&1.id, &1}))
    links = for op <- ops, do: SdmapSdk.Link.new("requests", remote.id, op.id)
    first = ops |> Enum.map(& &1.id) |> Enum.min()

    effects = SdmapWebmap.Facts.effects(links, by_id)
    assert {{"g.Pricing/GetQuote", "grpc", "call", "out", nil, ^first}} = effects.all
    assert effects.by_method == %{remote.id => places({[0], [0], {[], [], []}})}
  end

  test "what is not known of a method is the first of its effects, and of those of its callers" do
    e = env()
    save = e.by_key["com.x.Repo#save()V"]
    helper = e.by_key["com.x.Svc#helper()V"]
    gap = %{"code" => "unresolved_sql", "analyzer" => "x", "line" => 3}
    helper = put_in(helper.attributes["diagnostics"], [gap, %{gap | "line" => 5}])

    table =
      Element.new("dataset", "s", "a",
        name: "a",
        attributes: %{"contract" => %{"technology" => "sql"}}
      )

    by_id = Map.merge(e.by_id, %{helper.id => helper, table.id => table})

    links = [
      SdmapSdk.Link.new("calls", save.id, helper.id),
      SdmapSdk.Link.new("writes", helper.id, table.id)
    ]

    effects = SdmapWebmap.Facts.effects(links, by_id)
    assert elem(effects.all, 0) == {"unresolved sql", "not known", "gap", "out", nil, helper.id}

    assert effects.by_method == %{
             helper.id => places({[0, 1], [0, 1], {[], [], []}}),
             save.id => places({[], [0, 1], {[], [], []}})
           }
  end

  # The effects at a call of save(), which publishes to one channel itself and
  # calls helper(), which writes `n` tables.
  defp effects_of_save(n) do
    e = env()
    save = e.by_key["com.x.Repo#save()V"]
    helper = e.by_key["com.x.Svc#helper()V"]

    tables =
      for i <- 1..n do
        name = "t" <> String.pad_leading("#{i}", 4, "0")
        contract = %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
        Element.new("dataset", "s", name, name: name, attributes: contract)
      end

    channel =
      Element.new("channel", "s", "saved",
        name: "saved",
        attributes: %{"contract" => %{"technology" => "kafka"}}
      )

    others = [channel | tables]
    by_id = Map.merge(e.by_id, Map.new(others, &{&1.id, &1}))

    links = [
      SdmapSdk.Link.new("calls", save.id, helper.id),
      SdmapSdk.Link.new("publishes", save.id, channel.id)
      | for(t <- tables, do: SdmapSdk.Link.new("writes", helper.id, t.id))
    ]

    numbers = for {t, i} <- Enum.with_index(others, 100), into: e.numbers, do: {t.id, i}

    e =
      Map.merge(e, %{
        by_id: by_id,
        numbers: numbers,
        effects: SdmapWebmap.Facts.effects(links, by_id)
      })

    flow = straight([call("com.x.Repo#save()V", 1)])
    [_, ["action", _, _, _, _, _, [_, effects]], _] = Activity.build(method(flow), e, 10)["nodes"]
    {effects, e}
  end

  test "a call names all of its effects by their numbers, the direct ones first" do
    # As many as are drawn: no number and no list.
    assert {drawn, _e} = effects_of_save(5)
    assert length(drawn) == 6

    {effects, e} = effects_of_save(45)
    {drawn, [46, {:listed, key, numbers}]} = Enum.split(effects, 6)
    assert key == Activity.EffectSets.key(numbers, e.effects.digests)
    listed = Enum.map(numbers, &Activity.effect_json(&1, e.effects.all, e.numbers))
    assert Enum.take(listed, 6) == drawn
    assert ["saved", "kafka", "channel", "out", 0 | _] = hd(listed)

    assert Enum.map(tl(listed), &hd/1) ==
             for(i <- 1..45, do: "t" <> String.pad_leading("#{i}", 4, "0"))

    assert numbers == Enum.sort(numbers)
  end

  test "a call of a method that leaves the application by a contract names it and opens nothing" do
    e = env()
    svc = e.by_key["com.x.Svc"]
    save = e.by_key["com.x.Repo#save()V"]

    op =
      Element.new("operation", "s", "op",
        name: "GET /owners",
        attributes: %{"contract" => %{"technology" => "http"}}
      )

    table =
      Element.new("dataset", "s", "t",
        name: "owners",
        attributes: %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
      )

    remote =
      Element.new("function", "s", "com.x.Svc#remote()V",
        name: "remote()",
        parent: svc.id,
        attributes: %{"control_flow" => straight([])}
      )

    by_id = Map.merge(e.by_id, %{op.id => op, table.id => table, remote.id => remote})

    # The reads of a class and the offer of an operation do not leave; a
    # contract that the output hides is "…".
    links = [
      SdmapSdk.Link.new("requests", remote.id, op.id),
      SdmapSdk.Link.new("reads", save.id, table.id),
      SdmapSdk.Link.new("writes", save.id, String.duplicate("f", 64)),
      SdmapSdk.Link.new("reads", remote.id, e.by_key["com.x.Item"].id),
      SdmapSdk.Link.new("exposes", remote.id, op.id)
    ]

    effects = SdmapWebmap.Facts.effects(links, by_id)
    owners = {"owners", "sql", "table", "in", "table:" <> table.id, table.id}
    hidden = {"…", nil, "other", "out", nil, nil}
    # The call names the parameters of the method that serves it.
    get = {"GET /owners", "http", "call", "out", "method:" <> remote.id, op.id}
    assert effects.all == {get, owners, hidden}

    assert effects.by_method == %{
             remote.id => places({[0], [0], {[], [], []}}),
             save.id => places({[1, 2], [1, 2], {[], [], []}})
           }

    e =
      %{e | by_key: Map.put(e.by_key, remote.key, remote), by_id: by_id}
      |> Map.put(:effects, effects)
      |> Map.put(:files, %{save.id => "repofile"})

    flow =
      straight([
        call("com.x.Repo#save()V", 1),
        %{"kind" => "decision", "condition" => "ok()", "line" => 2},
        call("com.x.Svc#remote()V", 3)
      ])

    # remote() is a helper, but a boundary: no activity of its own.
    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}
    {all, _} = bean([run], e, 10)
    assert Map.keys(all) == ["5"]

    get = ["GET /owners", "http", "call", "out", 8, {:structure, "method:" <> remote.id}]

    assert [
             _,
             [
               "action",
               1,
               "RepoBean.save()",
               3,
               [],
               [],
               [
                 nil,
                 [
                   ["owners", "sql", "table", "in", 0, {:structure, "table:" <> _}],
                   ["…", nil, "other", "out", 0]
                 ]
               ]
             ],
             _,
             [
               "internal",
               3,
               _,
               _,
               _,
               _,
               [_, _, [["Svc.remote()", nil, [^get]]], [^get]]
             ],
             _
           ] = all["5"]["nodes"]
  end

  test "a call of code that several applications share has the effects of the caller's own" do
    e = env()
    save = e.by_key["com.x.Repo#save()V"]

    # Each application has its own channel of one technology and address,
    # in its namespace; the shared code publishes to both.
    channel = fn source ->
      contract = SdmapSpec.Contract.attribute("message", "bus", source, "placed")
      key = SdmapSpec.Contract.key("bus", source, "placed")
      Element.new("channel", source, key, name: "Placed", attributes: %{"contract" => contract})
    end

    [first, second] = Enum.map(~w(a b), channel)
    by_id = Map.merge(e.by_id, %{first.id => first, second.id => second})

    links = [
      SdmapSdk.Link.new("publishes", save.id, first.id),
      SdmapSdk.Link.new("publishes", save.id, second.id)
    ]

    effects = SdmapWebmap.Facts.effects(links, by_id)

    place = fn c ->
      places([Enum.find_index(Tuple.to_list(effects.all), &(elem(&1, 5) == c.id))])
    end

    assert effects.by_method == %{save.id => places({[0, 1], [0, 1], {[], [], []}})}
    assert effects.elsewhere == %{"a" => place.(second), "b" => place.(first)}

    e =
      %{e | by_id: by_id, numbers: Map.merge(e.numbers, %{first.id => 20, second.id => 21})}
      |> Map.put(:effects, effects)
      |> Map.put(:files, %{save.id => "repofile"})

    # The numbers of the channels that the call of the shared code shows
    # in the activity of a method of that source.
    shown = fn source ->
      flow = straight([call("com.x.Repo#save()V", 1)])

      run = %{
        e.by_key["com.x.Svc#run()V"]
        | source: source,
          attributes: %{"control_flow" => flow}
      }

      {all, _} = bean([run], e, 10)
      [_, ["action", 1, "RepoBean.save()", 3, [], [], [nil, shown]], _] = all["5"]["nodes"]
      Enum.map(shown, &List.last/1)
    end

    assert shown.("a") == [20]
    assert shown.("b") == [21]
    # Code of a source that is none of these applications, such as the
    # shared code itself, runs in each of them.
    assert Enum.sort(shown.("s")) == [20, 21]
  end

  test "a method with effects of its own that calls further code opens" do
    e = env()
    svc = e.by_key["com.x.Svc"]

    op =
      Element.new("operation", "s", "GET /owners",
        name: "GET /owners",
        attributes: %{"contract" => %{"technology" => "http"}}
      )

    remote =
      Element.new("function", "s", "com.x.Svc#remote()V",
        name: "remote()",
        parent: svc.id,
        attributes: %{"control_flow" => straight([call("com.x.Svc#helper()V", 11)])}
      )

    by_id = Map.merge(e.by_id, %{op.id => op, remote.id => remote})
    helper = e.by_key["com.x.Svc#helper()V"]

    links = [
      SdmapSdk.Link.new("requests", remote.id, op.id),
      SdmapSdk.Link.new("calls", remote.id, helper.id)
    ]

    e =
      %{e | by_key: Map.put(e.by_key, remote.key, remote), by_id: by_id}
      |> Map.put(:effects, SdmapWebmap.Facts.effects(links, by_id))
      |> Map.put(:calling, MapSet.new([remote.id]))

    run = %{
      e.by_key["com.x.Svc#run()V"]
      | attributes: %{"control_flow" => straight([call("com.x.Svc#remote()V", 1)])}
    }

    {all, _} = bean([run], e, 10)
    key = Activity.key(remote, e)
    assert Map.has_key?(all, key)
    # Its own effect stays on the node and in its activity.
    get = ["GET /owners", "http", "call", "out", 0]

    assert [_, ["internal", 1, _, _, _, _, [_, _, [["Svc.remote()", ^key, [^get]]], _]], _] =
             all["5"]["nodes"]

    assert all[key]["effects"] == [get]
  end

  test "tables that a query only joins are joins of its root's table, where that is shown" do
    e = env()
    svc = e.by_key["com.x.Svc"]
    sql = %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
    table = fn name -> Element.new("dataset", "s", name, name: name, attributes: sql) end
    [product, tag, price, region] = Enum.map(~w(product tag price region), table)
    entity = Element.new("unit", "s", "com.x.Product", name: "Product")

    method = fn name ->
      Element.new("function", "s", "com.x.Svc##{name}()V",
        name: name <> "()",
        parent: svc.id,
        attributes: %{"control_flow" => straight([call("com.x.Svc#helper()V", 11)])}
      )
    end

    [find, lone] = Enum.map(~w(find lone), method)
    helper = e.by_key["com.x.Svc#helper()V"]
    via = fn path -> %{"via" => [%{"entity" => "com.x.Product", "path" => path}]} end

    links = [
      SdmapSdk.Link.new("maps", entity.id, product.id),
      # find() names the product and joins its tags and prices; the
      # region is named and joined.
      SdmapSdk.Link.new("reads", find.id, product.id),
      SdmapSdk.Link.new("reads", find.id, tag.id, via.("tags")),
      SdmapSdk.Link.new("reads", find.id, price.id, via.("prices")),
      SdmapSdk.Link.new("reads", find.id, region.id, Map.put(via.("region"), "named", true)),
      SdmapSdk.Link.new("calls", find.id, helper.id),
      # lone() joins the tags, but its root's table is not among its effects.
      SdmapSdk.Link.new("reads", lone.id, tag.id, via.("tags")),
      SdmapSdk.Link.new("calls", lone.id, helper.id)
    ]

    elements = [product, tag, price, region, entity, find, lone]
    by_id = Map.merge(e.by_id, Map.new(elements, &{&1.id, &1}))

    e =
      %{e | by_key: Map.merge(e.by_key, %{find.key => find, lone.key => lone}), by_id: by_id}
      |> Map.put(:effects, SdmapWebmap.Facts.effects(links, by_id))
      |> Map.put(:calling, MapSet.new([find.id, lone.id]))

    flow = straight([call(find.key, 1), call(lone.key, 2)])
    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}
    {all, _} = bean([run], e, 10)

    names = fn m ->
      for [name, "sql", "table", "in", 0 | rest] <- all[Activity.key(m, e)]["effects"],
          do: {name, Enum.at(rest, 2, 0)}
    end

    assert names.(find) == [{"product", 2}, {"region", 0}]
    assert names.(lone) == [{"tag", 0}]

    # The table that joins others names its data model as any other.
    model = {:structure, "table:" <> product.id}
    assert [_, _, _, _, 0, ^model | _] = hd(all[Activity.key(find, e)]["effects"])
  end

  test "the effects of a call that may not run are only possible" do
    e = env()
    [run, save] = Enum.map(["com.x.Svc#run()V", "com.x.Repo#save()V"], &e.by_key[&1])

    [table, log, file] =
      for {name, technology} <- [{"owners", "sql"}, {"log", "sql"}, {"report", "file"}],
          do:
            Element.new("dataset", "s", "sql s " <> name,
              name: name,
              attributes: %{"contract" => %{"technology" => technology}, "shape" => "table"}
            )

    by_id = Map.merge(e.by_id, %{table.id => table, log.id => log, file.id => file})

    shown = fn attributes ->
      links = [
        SdmapSdk.Link.new("calls", run.id, save.id, attributes),
        SdmapSdk.Link.new("writes", save.id, table.id),
        SdmapSdk.Link.new("writes", save.id, file.id),
        SdmapSdk.Link.new("writes", save.id, log.id, %{"runs" => "possible"})
      ]

      e = Map.merge(e, %{by_id: by_id, effects: SdmapWebmap.Facts.effects(links, by_id)})

      {all, _} =
        bean(
          [%{run | attributes: %{"control_flow" => straight([call(save.key, 1)])}}],
          e,
          10
        )

      [_, node, _] = all[Activity.key(run, e)]["nodes"]

      for [name, _, _, "out", deep | _] <- Enum.at(node, 6) |> List.last(),
          do: {name, deep}
    end

    file = &{"report", &1}
    assert Enum.sort(shown.(%{})) == [{"log", 2}, {"owners", 0}, file.(0)]
    assert Enum.sort(shown.(%{"runs" => "possible"})) == [{"log", 2}, {"owners", 2}, file.(2)]
    # No transaction holds a file back.
    assert Enum.sort(shown.(%{"persists" => "possible"})) == [{"log", 2}, {"owners", 2}, file.(0)]
  end

  test "a method of another bean that is no behaviour opens from that bean's file" do
    e = env()
    repo = e.by_key["com.x.Repo"]

    prep =
      Element.new("function", "s", "com.x.Repo#prep()V",
        name: "prep()",
        parent: repo.id,
        attributes: %{"control_flow" => straight([])}
      )

    save = %{e.by_key["com.x.Repo#save()V"] | attributes: %{"control_flow" => straight([])}}

    e =
      %{
        e
        | by_key: Map.merge(e.by_key, %{prep.key => prep, save.key => save}),
          by_id: Map.merge(e.by_id, %{prep.id => prep, save.id => save})
      }
      |> Map.put(:effects, SdmapWebmap.Facts.effects([], e.by_id))
      |> Map.put(:files, %{prep.id => "repofile", save.id => "repofile"})

    flow = straight([call("com.x.Repo#save()V", 1), call("com.x.Repo#prep()V", 2)])
    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}

    # Neither is built in Svc's file: both are in Repo's.
    {all, []} = bean([run], e, 10)
    assert Map.keys(all) == ["5"]
    key = Activity.key(prep, e)

    assert [
             _,
             ["action", 1, "RepoBean.save()", 3, [], [], ["repofile", []]],
             ["internal", 2, _, _, _, _, [_, _, [["Repo.prep()", ["repofile", ^key], []]], _]],
             _
           ] = all["5"]["nodes"]
  end

  # A step `creation` as an analyzer marks it.
  defp creation(nodes, parts, more \\ %{}) do
    Map.merge(
      %{"layer" => "x", "kind" => "creation", "nodes" => nodes, "parts" => parts},
      more
    )
  end

  # Any language: only the marked step says what the calls do.
  test "a marked creation is one block, its calls as anywhere else" do
    flow =
      straight([
        call("item:new/0", 1),
        call("com.x.Repo#save()V", 2),
        call("item:id/2", 2) |> Map.put("from", [%{"node" => 1}, %{"node" => 2}]),
        call("item:label/2", 3) |> Map.put("from", [%{"node" => 3}, %{"parameter" => 0}]),
        call("item:done/1", 4)
      ])

    parts = [
      %{"node" => 3, "name" => "id", "argument" => 1, "calls" => [2]},
      %{"node" => 4, "name" => "label", "argument" => 1}
    ]

    step = creation([1, 2, 3, 4, 5], parts, %{"type" => "Item", "result" => "Item"})

    a =
      Activity.build(method(flow, %{"parameter_names" => ["name"], "steps" => [step]}), env(), 10)

    assert [
             ["initial", nil, nil, nil, [], [], nil],
             [
               "creation",
               1,
               "Create Item",
               nil,
               [],
               ["Item"],
               [
                 [
                   "step",
                   "id",
                   nil,
                   [["action", 2, "RepoBean.save()", 3, [], [], _]],
                   nil,
                   [],
                   "←"
                 ],
                 ["step", "label", "name", [], nil, [], "←"]
               ]
             ],
             ["final", nil, nil, nil, [], [], nil]
           ] = a["nodes"]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil]]
  end

  test "a creation has the fields it reads as inputs, and a lambda as a step" do
    this = %{"this" => true}

    flow =
      straight([
        call("item:new/0", 1),
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "source", "line" => 1},
        call("source:next/1", 1) |> Map.put("on", %{"field" => "source", "of" => this}),
        call("item:id/1", 2) |> Map.put("from", [%{"node" => 3}]),
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "label", "line" => 3},
        call("item:label/1", 3) |> Map.put("from", [%{"field" => "label", "of" => this}]),
        call("com.x.Svc#lambda$run$0()V", 4) |> Map.put("lambda", true),
        call("item:then/1", 4) |> Map.put("from", [%{"node" => 7}])
      ])

    parts = [
      %{"node" => 4, "name" => "id", "argument" => 0, "calls" => [3]},
      %{"node" => 6, "name" => "label", "argument" => 0},
      %{"node" => 8, "name" => "then", "argument" => 0, "calls" => [7]}
    ]

    step = creation(Enum.to_list(1..8), parts)
    a = Activity.build(method(flow, %{"steps" => [step]}), env(), 10)

    assert [_, ["creation", 1, "Create object", nil, [source], [], steps], _] = a["nodes"]
    assert source =~ "source"

    assert [
             ["step", "id", nil, [["internal" | _]], nil, [], "←"],
             ["step", "label", "label", [], nil, [], "←"],
             ["step", "then", nil, [_lambda], nil, [], "←"]
           ] = steps
  end

  test "of nested creations the outer one stands for the inner, of equal ones the later" do
    flow = straight([call("a:a/1", 1), call("a:b/1", 2), call("a:c/1", 3)])
    part = fn i, name -> %{"node" => i, "name" => name} end

    names = fn steps ->
      a = Activity.build(method(flow, %{"steps" => steps}), env(), 10)
      for ["creation", _, _, _, _, _, parts] <- a["nodes"], do: Enum.map(parts, &Enum.at(&1, 1))
    end

    inner = creation([1, 2], [part.(1, "inner")])
    outer = creation([1, 2, 3], [part.(1, "outer")])
    higher = creation([1, 2, 3], [part.(1, "higher")])
    assert names.([inner, outer]) == [["outer"]]
    assert names.([outer, higher]) == [["higher"]]
  end

  test "a loop that only adds an element to an attribute is the step of that attribute, its adder last" do
    e = env()
    builder = "com.x.Item$Builder"
    tag = "#{builder}#tag(Ljava/lang/String;)Lcom/x/Item$Builder;"
    adder = Element.new("function", "s", tag, name: "tag")
    e = %{e | by_key: Map.put(e.by_key, tag, adder)}
    each = %{"element" => "java.lang.String", "variable" => "t", "over" => "raw"}
    on = fn node, i -> Map.put(node, "on", %{"node" => i}) end

    nodes = [
      %{"kind" => "initial"},
      call("com.x.Item#builder()Lcom/x/Item$Builder;", 1),
      call("java.util.List#iterator()Ljava/util/Iterator;", 2)
      |> Map.put("on", %{"parameter" => 0}),
      %{"kind" => "merge"},
      call("java.util.Iterator#hasNext()Z", 2) |> on.(2),
      %{"kind" => "decision", "condition" => "hasNext()", "for_each" => each, "line" => 2},
      call("java.util.Iterator#next()Ljava/lang/Object;", 2) |> on.(2),
      call("java.lang.String#isBlank()Z", 3) |> on.(6),
      %{"kind" => "decision", "condition" => "!isBlank()", "line" => 3},
      call(tag, 3) |> on.(1) |> Map.put("from", [%{"node" => 6}]),
      call("com.x.Item$Builder#build()Lcom/x/Item;", 4) |> on.(1),
      %{"kind" => "final"}
    ]

    edges =
      for {f, t, g} <- [
            {0, 1, nil},
            {1, 2, nil},
            {2, 3, nil},
            {3, 4, nil},
            {4, 5, nil},
            {5, 6, "true"},
            {5, 10, "false"},
            {6, 7, nil},
            {7, 8, nil},
            {8, 3, "false"},
            {8, 9, "true"},
            {9, 3, nil},
            {10, 11, nil}
          ],
          do: if(g, do: %{"from" => f, "to" => t, "guard" => g}, else: %{"from" => f, "to" => t})

    flow = %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}

    loop = %{
      "head" => 5,
      "node" => 9,
      "name" => "tags",
      "body" => [%{"call" => 7}, %{"decision" => 8, "on" => "true", "back" => "false"}]
    }

    steps = %{
      "steps" => [
        creation(Enum.to_list(1..10), [loop], %{"type" => "com.x.Item", "result" => "com.x.Item"}),
        %{"layer" => "java", "kind" => "iteration", "head" => 5, "nodes" => [2, 3, 4, 5, 6]}
      ]
    }

    a = Activity.build(method(flow, steps), e, 10)

    assert [
             ["initial" | _],
             [
               "creation",
               1,
               "Create Item",
               nil,
               [],
               ["Item"],
               [
                 [
                   "loop",
                   "tags",
                   "+=",
                   "↻ for each String t in raw",
                   [
                     ["call", ["internal", 3, _, _, _, _, [["String.isBlank()"] | _]]],
                     ["test", "!isBlank()", "true", "false"],
                     ["call", ["internal", 3, _, _, _, _, [["Item.Builder.tag()"] | _]]]
                   ]
                 ]
               ]
             ],
             ["final" | _]
           ] = a["nodes"]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil]]
  end

  test "calls that prepare a message are one step with the message as output" do
    builders = %{
      "com.g.Hello" => {"Hello", :message},
      "com.g.Hello$Builder" => {"Hello", :builder},
      "com.g.Order" => {"Order", :message},
      "com.g.Order$Builder" => {"Order", :builder}
    }

    e = Map.put(env(), :builders, builders)

    flow =
      straight([
        call("com.g.Hello#newBuilder()Lcom/g/Hello$Builder;", 1),
        call("java.lang.String#trim()Ljava/lang/String;", 2),
        call("com.g.Hello$Builder#setName(Ljava/lang/String;)Lcom/g/Hello$Builder;", 2),
        call("com.g.Hello$Builder#build()Lcom/g/Hello;", 3),
        call("com.x.Repo#save()V", 4),
        call("com.g.Order#newBuilder()Lcom/g/Order$Builder;", 5),
        call("com.g.Order$Builder#setItem(Ljava/lang/String;)Lcom/g/Order$Builder;", 5),
        call("com.g.Hello#getName()Ljava/lang/String;", 6)
      ])

    a = Activity.build(method(flow), e, 10)

    assert [
             _,
             [
               "prepare",
               1,
               "Prepare Hello",
               nil,
               [],
               ["Hello"],
               [
                 ["String.trim()"],
                 [],
                 [
                   ["Hello.newBuilder()", nil, []],
                   ["String.trim()", nil, []],
                   ["Hello.Builder.setName()", nil, []],
                   ["Hello.Builder.build()", nil, []]
                 ],
                 []
               ]
             ],
             ["action", 4, "RepoBean.save()", 3, [], [], _],
             # Without build() the step hands on the builder; a getter of
             # the message prepares nothing.
             [
               "prepare",
               5,
               "Prepare Order",
               nil,
               [],
               ["Order.Builder"],
               [["Hello.getName()"], _, _, _]
             ],
             _
           ] = a["nodes"]

    # Without builders, the same calls are internal steps.
    plain = Activity.build(method(flow), env(), 10)
    assert Enum.map(plain["nodes"], &hd/1) == ~w(initial internal action internal final)
  end

  # Svc calls two gRPC methods through stubs in its fields: GetQuote, which
  # PricingEndpoint (a bean) serves, and Reserve, which two classes serve.
  # Each request carries Basket and gives back a reply.
  defp with_requests(m, quotes \\ %{}) do
    stub = "com.g.PricingStub"
    e = env()
    svc = e.by_key["com.x.Svc"]
    svc = put_in(svc.attributes["fields"], [%{"name" => "pricing", "type" => stub}])

    contract = fn address ->
      Element.new("operation", "s", "grpc " <> address,
        name: "shop.v1." <> address,
        attributes: %{
          "contract" => %{"technology" => "grpc", "address" => "shop.v1." <> address},
          "short_name" => address
        }
      )
    end

    quote_op = contract.("Pricing/GetQuote")
    reserve_op = contract.("Warehouse/Reserve")
    basket = Element.new("data_type", "s", "grpc shop.v1.Basket", name: "Basket")
    reply = Element.new("data_type", "s", "grpc shop.v1.Quote", name: "Quote")
    endpoint = Element.new("unit", "s", "com.s.PricingEndpoint", name: "PricingEndpoint")
    bean = Element.new("component", "s", "pricingEndpoint", name: "PricingEndpoint")

    handler =
      Element.new("function", "s", "com.s.PricingEndpoint#getQuote(Lshop/Basket;)V",
        name: "getQuote(Basket)",
        parent: endpoint.id,
        attributes: %{"parameters" => ["shop.Basket"]}
      )

    reserve_a = Element.new("function", "s", "com.a.Store#reserve()V", name: "reserve()")
    reserve_b = Element.new("function", "s", "com.b.Store#reserve()V", name: "reserve()")

    links = [
      SdmapSdk.Link.new("requests", m.id, quote_op.id, quotes),
      SdmapSdk.Link.new("requests", m.id, reserve_op.id, %{"lines" => [4]}),
      SdmapSdk.Link.new("exposes", handler.id, quote_op.id),
      SdmapSdk.Link.new("exposes", reserve_a.id, reserve_op.id),
      SdmapSdk.Link.new("exposes", reserve_b.id, reserve_op.id),
      SdmapSdk.Link.new("carries", quote_op.id, basket.id, %{"role" => "request"}),
      SdmapSdk.Link.new("carries", quote_op.id, reply.id, %{"role" => "response"})
    ]

    new = [quote_op, reserve_op, basket, reply, endpoint, bean, handler, reserve_a, reserve_b, m]
    numbered = Enum.with_index(new, 20)
    elements = [svc | Map.values(Map.delete(e.by_id, svc.id))] ++ new
    by_id = Map.new(elements, &{&1.id, &1})

    by_key = for(x <- elements, x.type in ["unit", "function"], into: %{}, do: {x.key, x})

    e
    |> Map.merge(%{
      by_key: by_key,
      fields: Activity.fields(by_key),
      by_id: by_id,
      numbers: Map.merge(e.numbers, Map.new(numbered, fn {x, n} -> {x.id, n} end)),
      ids: Map.merge(e.ids, Map.new(numbered, fn {x, n} -> {n, x.id} end)),
      beans: Map.put(e.beans, 24, 25),
      effects: SdmapWebmap.Facts.effects(links, by_id),
      requests: SdmapUml.Requests.index(elements, links)
    })
  end

  test "a request whose answer the method does not wait for is a branch of a fork" do
    flow = straight([call("com.g.PricingStub#getQuote()V", 2), call("com.x.Repo#save()V", 5)])
    m = method(flow)
    kinds = fn e -> for [kind | _] <- Activity.build(m, e, 10)["nodes"], do: kind end

    refute "fork" in kinds.(with_requests(m, %{"nodes" => [1]}))
    assert "fork" in kinds.(with_requests(m, %{"nodes" => [1], "synchronous" => false}))
  end

  test "a lambda whose body makes a request stays a node, after the call that gets it" do
    body =
      Element.new("function", "s", "com.x.Svc#lambda$m$0()V",
        name: "lambda$m$0()",
        parent: env().by_key["com.x.Svc"].id,
        attributes: %{
          "access" => ["private", "static", "synthetic"],
          "control_flow" => straight([call("org.web.Client#reserve()Lorg/web/Client$Spec;", 4)])
        }
      )

    e = with_requests(body)

    flow =
      straight([
        ref(body.key, 4),
        call("java.util.Optional#map(Ljava/util/function/Function;)Ljava/util/Optional;", 4)
        |> from([1])
      ])

    a = Activity.build(method(flow), e, 10)

    assert [
             ["initial" | _],
             ["internal", 4, nil, nil, [], [], [["Optional.map()"], [], _, []]],
             ["lambda", 4, "Warehouse/Reserve", nil, [], [], _],
             ["final" | _]
           ] = a["nodes"]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil]]
  end

  test "a call that makes a request is an action to its handler that splits the steps around it" do
    flow =
      straight([
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "pricing", "line" => 2},
        call("java.lang.String#trim()Ljava/lang/String;", 2),
        call("com.g.PricingStub#getQuote(Lshop/Basket;)Lshop/Quote;", 2)
        |> Map.put("on", %{"field" => "pricing", "of" => %{"this" => true}}),
        call("java.lang.String#strip()Ljava/lang/String;", 3),
        call("org.web.Client#reserve()Lorg/web/Client$Spec;", 4),
        call("org.web.Client$Spec#send()V", 4)
      ])

    m =
      method(flow, %{
        "grpc" => %{
          "requests" => [
            %{"address" => "shop.v1.Pricing/GetQuote", "stub" => "com.g.PricingStub"}
          ]
        }
      })

    e = with_requests(m)
    a = Activity.build(m, e, 10)

    assert [
             ["initial" | _],
             ["internal", 2, nil, nil, [], [], [["String.trim()"] | _]],
             [
               "action",
               2,
               "Pricing/GetQuote → PricingEndpoint.getQuote(…)",
               26,
               # The stub's field goes to the call made on it.
               ["pricing : PricingStub"],
               [],
               [nil, effects]
             ],
             ["internal", 3, nil, nil, [], [], [["String.strip()"] | _]],
             # Two classes serve Reserve: a branch for each, the chain one call.
             ["decision", 4, "Warehouse/Reserve", nil, [], [], false],
             ["final" | _],
             ["action", 4, "Warehouse/Reserve → Store.reserve()", 27 | _],
             ["action", 4, "Warehouse/Reserve → Store.reserve()", 28 | _],
             ["merge" | _]
           ] = a["nodes"]

    # The call sends Basket (in, on its left) and receives Quote (out),
    # in place of its contract.
    assert [
             ["Basket", "grpc", "message", "in", 0 | _],
             ["Quote", "grpc", "message", "out", 0 | _]
           ] = effects

    # The frame shows the contract alone, no gRPC message.
    assert Enum.any?(a["effects"], &match?(["shop.v1.Pricing/GetQuote", "grpc", "call" | _], &1))
    refute Enum.any?(a["effects"], &match?([_, "grpc", "message" | _], &1))
  end

  test "a request behind a call of the application's own is a step after this call" do
    own = "com.b.Store#reserve()V"

    m =
      method(%{
        straight([call("org.web.Ids#next()V", 4), call(own, 4), call("org.web.Log#log()V", 5)])
        | "regions" => [%{"nodes" => [2], "handler" => 3, "exception" => "any"}]
      })

    e = with_requests(m)
    op = named(e, "shop.v1.Pricing/GetQuote")
    pkg = Element.new("namespace", "s", "com.b")

    build = fn attributes ->
      sends = SdmapSdk.Link.new("publishes", m.id, op, attributes)
      serves = SdmapSdk.Link.new("exposes", named(e, "com.s.PricingEndpoint"), op)
      elements = [pkg | Map.values(e.by_id)]
      Activity.build(m, %{e | requests: SdmapUml.Requests.index(elements, [sends, serves])}, 10)
    end

    a = build.(%{"lines" => [4], "nodes" => [2]})
    at = fn text -> Enum.find_index(a["nodes"], &(inspect(&1, limit: :infinity) =~ text)) end
    {store, sent} = {at.("reserve()"), at.("Pricing/GetQuote → ")}
    assert [store, sent, nil] in a["edges"]
    assert for([^store, to | _] <- a["edges"], do: to) == [sent]
    assert [[inside | _]] = a["regions"]
    assert store in inside and sent in inside
  end

  test "a message to a listener that may not receive it says so" do
    m = method(straight([call("org.web.Client#reserve()V", 4)]))
    e = with_requests(m)

    [op, a, b] =
      for name <- ~w(shop.v1.Warehouse/Reserve com.a.Store com.b.Store), do: named(e, name)

    labels = fn listeners, more, kind ->
      sends = SdmapSdk.Link.new("publishes", m.id, op, %{"lines" => [4]})

      heard =
        for l <- listeners,
            do: SdmapSdk.Link.new("listens", l, op, Map.put(more, "heuristic", l == b))

      e = %{e | requests: SdmapUml.Requests.index(Map.values(e.by_id), [sends | heard])}
      for [^kind, 4, label | _] <- Activity.build(m, e, 10)["nodes"], do: label
    end

    sure = "Warehouse/Reserve → Store.reserve()"
    assert labels.([a], %{}, "action") == [sure]
    assert labels.([b], %{}, "action") == [sure <> " (possible)"]
    assert labels.([a, b], %{}, "action") == [sure, sure <> " (possible)"]

    # One of them, or each.
    assert labels.([a, b], %{}, "decision") == ["Warehouse/Reserve"]
  end

  test "all listeners of an event run, each when it is its turn" do
    m = method(straight([call("org.web.Client#reserve()V", 4), call("com.a.Store#after()V", 5)]))
    e = with_requests(m)

    [op, a, b] =
      for name <- ~w(shop.v1.Warehouse/Reserve com.a.Store com.b.Store), do: named(e, name)

    # The kinds of the steps, and the edges between them by their kinds.
    drawn = fn listeners ->
      sends = SdmapSdk.Link.new("publishes", m.id, op, %{"lines" => [4]})
      heard = for {l, more} <- listeners, do: SdmapSdk.Link.new("listens", l, op, more)
      e = %{e | requests: SdmapUml.Requests.index(Map.values(e.by_id), [sends | heard])}
      activity = Activity.build(m, e, 10)

      names =
        for [kind | rest] <- activity["nodes"] do
          case rest do
            [_, "Warehouse/Reserve → Store.reserve()" <> _ | _] -> "heard"
            [_, "Warehouse/Reserve" <> said | _] -> "sent" <> said
            _ -> kind
          end
        end

      refute "decision" in names

      for([f, t | _] <- activity["edges"], do: {Enum.at(names, f), Enum.at(names, t)})
      |> Enum.sort()
    end

    now = %{"synchronous" => true}
    # In a known order, one after another.
    fixed = drawn.([{a, Map.put(now, "precedence", 1)}, {b, Map.put(now, "precedence", 2)}])
    assert {"heard", "heard"} in fixed
    refute Enum.any?(fixed, fn {f, _} -> f == "fork" end)

    # In an order that nothing fixes: a fork with a way for each, and the method waits.
    open = drawn.([{a, now}, {b, now}])
    assert {"sent (listeners in any order)", "fork"} in open
    assert Enum.count(open, &(&1 == {"fork", "heard"})) == 2
    assert Enum.count(open, &(&1 == {"heard", "join"})) == 2

    # One in a thread of its own, or at the end of the transaction: the method goes on.
    for later <- [%{"synchronous" => false}, %{"phase" => "after_commit"}] do
      beside = drawn.([{a, now}, {b, later}])
      assert {"sent", "fork"} in beside
      assert Enum.count(beside, &(&1 == {"fork", "heard"})) == 2
      assert [{"heard", "flow_final"}] == Enum.filter(beside, &(elem(&1, 1) == "flow_final"))
    end
  end

  test "a listener that waits for the transaction stands behind the activity that begins it" do
    m = method(straight([call("org.web.Client#reserve()V", 4)]))
    e = with_requests(m)
    [op, a] = for name <- ~w(shop.v1.Warehouse/Reserve com.a.Store), do: named(e, name)
    sends = SdmapSdk.Link.new("publishes", m.id, op, %{"lines" => [4]})
    heard = SdmapSdk.Link.new("listens", a, op, %{"phase" => "after_commit"})
    e = %{e | requests: SdmapUml.Requests.index(Map.values(e.by_id), [sends, heard])}
    steps = fn activity -> for [_, _, text | _] <- activity["nodes"], text != nil, do: text end

    # Without a transaction that the map knows, it stands where the event is sent.
    assert ["Warehouse/Reserve → Store.reserve()" <> _] = steps.(Activity.build(m, e, 10))

    row = %{at: :behind, id: a, contract: "Sent", mark: " (after commit)", json: []}
    ends = %{m.id => [{:once, row}, {:sometimes, row}, :more]}
    activity = Activity.build(m, Map.put(e, :ends, ends), 10)

    assert ["Warehouse/Reserve", "Sent → Store." <> said, "Sent → " <> _, "… more"] =
             steps.(activity)

    assert said =~ "(after commit)"
    count = length(activity["nodes"])
    assert activity["aspects"]["own"] == [nil, count - 3, count - 2, count - 1]
    assert activity["nodes"] |> Enum.at(-2) |> List.last() == "if Sent was sent"

    # One that no row names, as another thread sends its event, stays where that is.
    ends = %{m.id => [{:once, %{row | id: m.id}}]}

    assert ["Warehouse/Reserve → Store.reserve()" <> _, "Sent → " <> _] =
             steps.(Activity.build(m, Map.put(e, :ends, ends), 10))
  end

  # The id of a contract by its name, or of the method of a class.
  defp named(e, name) do
    Enum.find_value(e.by_id, fn {id, x} ->
      if x.name == name or String.starts_with?(x.key, name <> "#"), do: id
    end)
  end

  test "a request that nothing in the map serves says so" do
    flow = straight([call("org.web.Client#reserve()V", 4)])
    m = method(flow)
    e = with_requests(m)

    links = [
      SdmapSdk.Link.new(
        "requests",
        m.id,
        e.by_id
        |> Map.values()
        |> Enum.find(&(&1.name == "shop.v1.Warehouse/Reserve"))
        |> Map.fetch!(:id),
        %{"lines" => [4], "heuristic" => true}
      )
    ]

    e = %{e | requests: SdmapUml.Requests.index(Map.values(e.by_id), links)}

    # The contract it leaves by (21) is named, for flows into other maps.
    assert [
             _,
             [
               "action",
               4,
               "Warehouse/Reserve → no provider in the map (possible)",
               nil,
               _,
               _,
               [_, _, nil, [21], "no provider in the map"]
             ],
             _
           ] =
             Activity.build(m, e, 10)["nodes"]
  end

  test "an offer of a contract names the code's number, file, key and label" do
    e = Map.put(with_requests(method(straight([]))), :files, %{})
    handler = Enum.find(Map.values(e.by_id), &(&1.name == "getQuote(Basket)"))

    assert [26, nil, nil, "PricingEndpoint.getQuote(…)", true] = Activity.offer(handler, true, e)

    e = %{e | files: %{handler.id => "f-pricing"}}
    assert [26, "f-pricing", key, _, false] = Activity.offer(handler, false, e)
    assert is_binary(key)
  end

  test "a request names the messages its contract carries: the request out, the response in" do
    op =
      Element.new("operation", "s", "grpc op",
        name: "pkg.Svc/Call",
        attributes: %{"contract" => %{"technology" => "grpc"}}
      )

    req = Element.new("data_type", "s", "grpc pkg.Req", name: "Req")
    rep = Element.new("data_type", "s", "grpc pkg.Rep", name: "Rep")
    by_id = Map.new([op, req, rep], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("requests", "m", op.id),
      SdmapSdk.Link.new("exposes", "server", op.id),
      SdmapSdk.Link.new("carries", op.id, req.id, %{"role" => "request"}),
      SdmapSdk.Link.new("carries", op.id, rep.id, %{"role" => "response"})
    ]

    effects = SdmapWebmap.Facts.effects(links, by_id)

    assert effects.all == {
             {"Rep", "grpc", "message", "in", "grpc pkg.Rep", rep.id},
             {"Req", "grpc", "message", "out", "grpc pkg.Req", req.id},
             {"pkg.Svc/Call", "grpc", "call", "out", nil, op.id}
           }

    # The method shows the contract alone; only its call shows the
    # messages. The side that offers the contract has no effects of it.
    assert effects.by_method == %{"m" => places({[2], [2], {[], [], []}})}
    assert effects.by_contract == %{op.id => places([0, 1, 2])}
  end

  test "messages of other technologies stay on the method that publishes" do
    queue =
      Element.new("channel", "s", "amqp q",
        name: "orders",
        attributes: %{"contract" => %{"technology" => "amqp"}}
      )

    msg = Element.new("data_type", "s", "java Order", name: "Order")
    by_id = Map.new([queue, msg], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("publishes", "m", queue.id),
      SdmapSdk.Link.new("carries", queue.id, msg.id)
    ]

    effects = SdmapWebmap.Facts.effects(links, by_id)

    assert {{"Order", "amqp", "message", "out", _, _}, {"orders", "amqp", _, "out", _, _}} =
             effects.all

    assert effects.by_method == %{"m" => places({[0, 1], [0, 1], {[], [], []}})}
  end

  test "a method that offers a contract has the messages it carries on its frame, the other way round" do
    op =
      Element.new("operation", "s", "grpc op",
        name: "pkg.Svc/Call",
        attributes: %{"contract" => %{"technology" => "grpc"}}
      )

    req = Element.new("data_type", "s", "grpc pkg.Req", name: "Req")
    rep = Element.new("data_type", "s", "grpc pkg.Rep", name: "Rep")
    serve = method(straight([call("java.util.Objects#hash()I", 1)]))
    by_id = Map.new([op, req, rep, serve], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("exposes", serve.id, op.id),
      SdmapSdk.Link.new("requests", "client", op.id),
      SdmapSdk.Link.new("carries", op.id, req.id, %{"role" => "request"}),
      SdmapSdk.Link.new("carries", op.id, rep.id, %{"role" => "response"})
    ]

    offered = Activity.offered(links, by_id)

    assert offered == %{
             serve.id => [
               {"Rep", "grpc", "message", "out", "grpc pkg.Rep", rep.id},
               {"Req", "grpc", "message", "in", "grpc pkg.Req", req.id}
             ]
           }

    e =
      env()
      |> Map.put(:offered, offered)
      |> Map.put(:effects, SdmapWebmap.Facts.effects(links, by_id))

    a = Activity.build(serve, e, 10)

    assert a["messages"] == [
             ["Rep", "grpc", "message", "out", 0, {:structure, "grpc pkg.Rep"}],
             ["Req", "grpc", "message", "in", 0, {:structure, "grpc pkg.Req"}]
           ]

    # Offering leaves nothing: no effects of the method's own, and it opens.
    refute Map.has_key?(a, "effects")
    refute Map.has_key?(Activity.build(serve, env(), 10), "messages")
  end

  # A class Util that is no bean, in file "c-util", with norm() calling
  # deep(), which sends to Kafka and calls the behaviour run() of bean Svc.
  defp with_util(e) do
    util = Element.new("unit", "s", "com.x.Util", name: "Util")

    channel =
      Element.new("channel", "s", "orders",
        name: "orders",
        attributes: %{"contract" => %{"technology" => "kafka"}}
      )

    norm =
      Element.new("function", "s", "com.x.Util#norm()V",
        name: "norm()",
        parent: util.id,
        attributes: %{"control_flow" => straight([call("com.x.Util#deep()V", 21)])}
      )

    deep =
      Element.new("function", "s", "com.x.Util#deep()V",
        name: "deep()",
        parent: util.id,
        attributes: %{
          "control_flow" =>
            straight([call("org.lib.Kafka#send()V", 31), call("com.x.Svc#run()V", 32)])
        }
      )

    send = Element.new("function", "s", "org.lib.Kafka#send()V", name: "send()")
    added = [util, channel, norm, deep]
    by_id = Map.merge(e.by_id, Map.new(added, &{&1.id, &1}))

    links = [
      SdmapSdk.Link.new("calls", norm.id, deep.id),
      SdmapSdk.Link.new("calls", deep.id, e.by_key["com.x.Svc#run()V"].id),
      SdmapSdk.Link.new("publishes", deep.id, channel.id)
    ]

    e =
      %{
        e
        | by_key: Map.merge(e.by_key, %{util.key => util, norm.key => norm, deep.key => deep}),
          by_id: by_id
      }
      |> Map.put(:classes, %{util.id => "c-util"})
      |> Map.put(:effects, SdmapWebmap.Facts.effects(links, by_id))

    {e, norm, deep, send}
  end

  test "calls into classes that are no beans open from the class's own file, down to the code" do
    {e, norm, deep, _send} = with_util(env())
    flow = straight([call("com.x.Util#norm()V", 1)])
    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}

    # The bean's file keeps its own activities; norm() is in Util's file.
    {all, outside} = bean([run], e, 10)
    assert Map.keys(all) == ["5"]
    assert outside == [norm]
    norm_key = Activity.key(norm, e)
    deep_key = Activity.key(deep, e)

    # The step names its activity in Util's file, and the effect it
    # reaches further in.
    kafka = ["orders", "kafka", "channel", "out", 1]

    assert [
             _,
             [
               "internal",
               1,
               _,
               _,
               _,
               _,
               [_, _, [["Util.norm()", ["c-util", ^norm_key], [^kafka]]], [^kafka]]
             ],
             _
           ] = all["5"]["nodes"]

    # Util's file holds norm() and deep(), which it reaches; deep() leaves
    # by Kafka itself, so norm() names that as deep() does: no activity to
    # open, but its own effect.
    files = classes(outside, e)
    assert Map.keys(files) == ["c-util"]
    assert Map.keys(files["c-util"]) |> Enum.sort() == Enum.sort([norm_key])

    assert [
             _,
             ["internal", 21, _, _, _, _, [_, _, [["Util.deep()", nil, [direct]]], [direct]]],
             _
           ] = files["c-util"][norm_key]["nodes"]

    assert direct == ["orders", "kafka", "channel", "out", 0]
    refute Map.has_key?(files["c-util"], deep_key)
  end

  test "code of a class that is no bean calls back into beans" do
    {e, norm, deep, _send} = with_util(env())
    # Without its own effect, deep() opens, and its call of run() is an
    # action of bean Svc again.
    e = Map.put(e, :effects, SdmapWebmap.Facts.effects([], e.by_id))
    files = classes([norm], e)
    deep_key = Activity.key(deep, e)
    assert Map.has_key?(files["c-util"], deep_key)

    assert Enum.any?(
             files["c-util"][deep_key]["nodes"],
             &match?(["action", 32, "SvcBean.run()", 5, _, _, _], &1)
           )
  end

  test "a file trigger starts a method, and a folder is drawn as a folder" do
    file = fn type, concept, path, extra ->
      Element.new(type, "s", "file - " <> path,
        name: path,
        attributes: %{
          "contract" => SdmapSpec.Contract.attribute(concept, "file", nil, path),
          "file" => Map.merge(%{"path" => path}, extra)
        }
      )
    end

    arrive = file.("trigger", "trigger", "/in/", %{"patterns" => ["*.xml", "{}.csv"]})
    folder = file.("dataset", "data", "/out/", %{"patterns" => ["{}.xml"]})
    sheet = file.("dataset", "data", "/etc/rates.csv", %{})
    by_id = Map.new([arrive, folder, sheet], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("handles", "m0", arrive.id),
      SdmapSdk.Link.new("writes", "m0", folder.id),
      SdmapSdk.Link.new("reads", "m0", sheet.id)
    ]

    assert Activity.offered(links, by_id) == %{
             "m0" => [{"/in/ *.xml, {}.csv", "file", "trigger", "in", nil, arrive.id}]
           }

    %{all: all} = SdmapWebmap.Facts.effects(links, by_id)

    assert Enum.sort(Tuple.to_list(all)) == [
             {"/etc/rates.csv", "file", "file", "in", nil, sheet.id},
             {"/out/ {}.xml", "file", "folder", "out", nil, folder.id}
           ]
  end

  test "a call in a method behind an entry has the effects it has for that entry" do
    method = &Element.new("function", "s", "x.Shop##{&1}()V", name: &1 <> "()", attributes: &2)
    flow = %{"control_flow" => straight([call("x.Shop#send()V", 1)])}
    send = method.("send", %{})
    [pdf, csv] = for n <- ~w(pdf csv), do: method.(n, %{})
    [invoice, orders] = for n <- ~w(invoice orders), do: method.(n, flow)

    [invoice_pdf, orders_csv] =
      files =
      for n <- ~w(invoice.pdf orders.csv) do
        contract = %{"technology" => "file", "address" => n}
        Element.new("dataset", "s", "file #{n}", name: n, attributes: %{"contract" => contract})
      end

    get = Element.new("operation", "s", "http GET /", name: "GET /")
    methods = [send, pdf, csv, invoice, orders]
    by_id = Map.new([get | methods] ++ files, &{&1.id, &1})
    only = fn m, to -> %{attributes: %{"calls" => %{send.id => [to.id]}}, from: m.id} end

    links =
      [
        SdmapSdk.Link.new("calls", invoice.id, send.id),
        SdmapSdk.Link.new("calls", orders.id, send.id),
        SdmapSdk.Link.new("calls", send.id, pdf.id),
        SdmapSdk.Link.new("calls", send.id, csv.id),
        SdmapSdk.Link.new("writes", pdf.id, invoice_pdf.id),
        SdmapSdk.Link.new("writes", csv.id, orders_csv.id)
      ] ++
        for %{from: from, attributes: a} <- [only.(invoice, pdf), only.(orders, csv)],
            do: SdmapSdk.Link.new("exposes", from, get.id, a)

    effects = SdmapWebmap.Facts.effects(links, by_id)
    # The method that both share has the effects of either.
    assert effects.by_method[send.id] == places({[], [0, 1], {[], [], []}})
    assert effects.entered[invoice.id][send.id] == places({[0], {[], [], []}})
    assert effects.entered[orders.id][send.id] == places({[1], {[], [], []}})

    # Also where something intercepts what the shared method calls.
    round = &if(&1 == send.id, do: [{&2, :always}])
    effects = SdmapWebmap.Facts.effects(links, by_id, %{}, %{}, intercepted: round)
    assert effects.entered[invoice.id][send.id] == places({[0], {[], [], []}})
    assert effects.entered[orders.id][send.id] == places({[1], {[], [], []}})

    e =
      Map.merge(env(), %{by_id: by_id, by_key: Map.new(methods, &{&1.key, &1}), effects: effects})

    {all, _} = bean([invoice], e, 10)
    shown = inspect(all, limit: :infinity)
    assert shown =~ "invoice.pdf"
    refute shown =~ "orders.csv"
  end

  test "effects reach through calls, cycles and dispatch, each component once" do
    ids = for i <- 0..5, do: "m#{i}"
    [m0, m1, m2, m3, m4, m5] = ids

    t =
      Element.new("dataset", "s", "t",
        name: "t",
        attributes: %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
      )

    impl = Element.new("function", "s", "Impl#x()V", name: "x()")
    by_id = %{t.id => t, impl.id => impl}

    links = [
      # m0 -> m1 <-> m2 -> m3 (writes t); m4 alone; m5 calls m4.
      SdmapSdk.Link.new("calls", m0, m1),
      SdmapSdk.Link.new("calls", m1, m2),
      SdmapSdk.Link.new("calls", m2, m1),
      SdmapSdk.Link.new("calls", m2, m3),
      SdmapSdk.Link.new("writes", m3, t.id),
      SdmapSdk.Link.new("calls", m5, m4),
      # m4 calls an interface method that Impl#x() implements, which reads t.
      SdmapSdk.Link.new("calls", m4, "iface", %{"dispatch" => true}),
      SdmapSdk.Link.new("reads", impl.id, t.id)
    ]

    effects = SdmapWebmap.Facts.effects(links, by_id, %{"iface" => [impl]})

    assert effects.all ==
             {{"t", "sql", "table", "in", "table:" <> t.id, t.id},
              {"t", "sql", "table", "out", "table:" <> t.id, t.id}}

    assert effects.by_method == %{
             m0 => places({[], [1], {[], [], []}}),
             m1 => places({[], [1], {[], [], []}}),
             m2 => places({[], [1], {[], [], []}}),
             m3 => places({[1], [1], {[], [], []}}),
             m4 => places({[], [0], {[0], [], []}}),
             m5 => places({[], [0], {[0], [], []}}),
             impl.id => places({[0], [0], {[], [], []}})
           }
  end

  test "effects behind a dispatched call are those of the methods its places reach" do
    table = fn name ->
      Element.new("dataset", "s", name,
        name: name,
        attributes: %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
      )
    end

    [a, b, p] = Enum.map(~w(a b p), table)
    code = %{"control_flow" => %{"nodes" => []}}
    impl_a = Element.new("function", "s", "A#x()V", name: "x()", attributes: code)
    impl_b = Element.new("function", "s", "B#x()V", name: "x()", attributes: code)
    iface = Element.new("function", "s", "I#x()V", name: "x()")
    by_id = Map.new([a, b, p, impl_a, impl_b, iface], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("calls", "m", iface.id, %{"dispatch" => true}),
      SdmapSdk.Link.new("writes", impl_a.id, a.id),
      SdmapSdk.Link.new("writes", impl_b.id, b.id),
      # What the map says about the interface method holds for every class.
      SdmapSdk.Link.new("reads", iface.id, p.id)
    ]

    implementations = %{iface.id => [impl_a, impl_b]}

    names = fn effects ->
      {_direct, all, _possible} = effects.by_method["m"]

      for i <- SdmapReach.Places.to_list(all), do: effects.all |> elem(i) |> elem(0)
    end

    assert names.(SdmapWebmap.Facts.effects(links, by_id, implementations)) == ["a", "b", "p"]

    reached = %{{"m", iface.id} => [impl_a.id]}
    assert names.(SdmapWebmap.Facts.effects(links, by_id, implementations, reached)) == ["a", "p"]
  end

  property "the effects do not depend on the order of the links" do
    links =
      for {f, t} <- [{"a", "b"}, {"b", "c"}, {"c", "a"}, {"c", "d"}, {"e", "d"}],
          do: SdmapSdk.Link.new("calls", f, t)

    links =
      links ++ [SdmapSdk.Link.new("requests", "d", "op"), SdmapSdk.Link.new("reads", "a", "ds")]

    by_id = %{
      "op" => Element.new("operation", "s", "op", name: "GET /x"),
      "ds" => Element.new("dataset", "s", "ds", name: "x")
    }

    expected = SdmapWebmap.Facts.effects(links, by_id)

    check all(order <- StreamData.list_of(StreamData.integer(), length: length(links))) do
      shuffled = links |> Enum.zip(order) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
      assert SdmapWebmap.Facts.effects(shuffled, by_id) == expected
    end
  end

  property "the activity depends on the flow alone, not on the order of its edges" do
    check all(order <- StreamData.list_of(StreamData.integer(), length: 9)) do
      flow =
        straight([
          call("com.x.Repo#save()V", 1),
          call("java.util.List#add(Ljava/lang/Object;)Z", 2),
          %{"kind" => "read", "class" => "com.x.Svc", "field" => "count", "line" => 3},
          call("com.x.Svc#run()V", 4)
        ])

      shuffled =
        Map.update!(flow, "edges", fn edges ->
          edges |> Enum.zip(order) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
        end)

      assert Activity.build(method(shuffled), env(), 10) ==
               Activity.build(method(flow), env(), 10)
    end
  end

  # ---- Code in parallel ----

  # Lambdas λ:1 to λ:n that call Repo.save() each, their nodes and those of
  # `pool.submit(λ)`, by the numbers these stand at in a flow.
  defp tasks(places) do
    Enum.reduce(places, {env(), []}, fn i, {e, nodes} ->
      {e, body} = with_lambda(e, "lambda$m$#{i}", i)
      submit = call("java.util.concurrent.ExecutorService#submit(Ljava/lang/Runnable;)V", i)
      submit = submit |> from([i]) |> Map.put("parallel", true)
      {e, nodes ++ [ref(body.key, i), submit]}
    end)
  end

  defp waits(key, nodes),
    do: "java.util.concurrent." |> Kernel.<>(key) |> call(9) |> Map.put("waits_for", nodes)

  # Its nodes as `{kind, text}`, and its edges.
  defp drawn(flow, e, attributes \\ %{}) do
    a = Activity.build(method(flow, attributes), e, 10)

    text = fn
      ["internal", _, _, _, _, _, [names | _]] -> Enum.join(names, ", ")
      [_, _, text | _] -> text
    end

    {for([kind | _] = n <- a["nodes"], do: {kind, text.(n)}),
     Enum.map(a["edges"], &Enum.take(&1, 2))}
  end

  test "an effect of a step says that it happens in a thread that the step does not wait for" do
    method = &Element.new("function", "s", "x.Shop##{&1}()V", name: &1 <> "()", attributes: &2)
    store = method.("store", %{})
    starts = Map.merge(call("Pool", 1), %{"parallel" => true, "handed" => [store.key]})
    contract = %{"technology" => "sql", "address" => "t"}
    table = Element.new("dataset", "s", "sql t", name: "t", attributes: %{"contract" => contract})

    marks = fn nodes ->
      send = method.("send", %{"control_flow" => straight(nodes)})
      shop = method.("shop", %{"control_flow" => straight([call(send.key, 1)])})
      by_id = Map.new([store, send, shop, table], &{&1.id, &1})

      links = [
        SdmapSdk.Link.new("calls", shop.id, send.id),
        SdmapSdk.Link.new("calls", send.id, store.id),
        SdmapSdk.Link.new("writes", store.id, table.id)
      ]

      effects = SdmapWebmap.Facts.effects(links, by_id)
      by_key = Map.new([store, send, shop], &{&1.key, &1})
      e = Map.merge(env(), %{by_id: by_id, by_key: by_key, effects: effects})

      for [_, _, _, _, _, _, [_, _, _, effects]] <- Activity.build(shop, e, 10)["nodes"],
          ["t", _, _, _, mark | _] <- effects,
          do: mark
    end

    assert marks.([starts]) == [17]
    assert marks.([starts, Map.put(call("Future#get", 2), "waits_for", [1])]) == [1]
  end

  test "tasks are branches between a fork and the join that waits for them" do
    {e, nodes} = tasks([1, 3])
    save = call("com.x.Repo#save()V", 6)
    flow = straight(nodes ++ [save, waits("Future#get()V", [2, 4]), save])

    assert drawn(flow, e) ==
             {[
                {"initial", nil},
                {"fork", nil},
                {"internal", "ExecutorService.submit(λ:1)"},
                {"internal", "ExecutorService.submit(λ:3)"},
                {"action", "RepoBean.save()"},
                {"join", "Future.get()"},
                {"action", "RepoBean.save()"},
                {"final", nil}
              ], [[0, 1], [1, 2], [1, 3], [1, 4], [2, 5], [3, 5], [4, 5], [5, 6], [6, 7]]}
  end

  test "a task that nobody waits for ends its branch, one that is waited for at once is a step" do
    {e, nodes} = tasks([1])
    save = call("com.x.Repo#save()V", 6)

    assert {[_, {"fork", nil}, {"internal", _}, {"flow_final", nil}, {"action", _}, _],
            [[0, 1], [1, 2], [1, 4], [2, 3], [4, 5]]} = drawn(straight(nodes ++ [save]), e)

    # So does one before a merge that no other way reaches.
    alone = straight(nodes ++ [%{"kind" => "merge"}, waits("Future#get()V", [2]), save])
    assert {[_, {"internal", _}, {"action", _}, _], _} = drawn(alone, e)

    assert {[_, {"internal", "ExecutorService.submit(λ:1), Future.get()"}, {"action", _}, _], _} =
             drawn(straight(nodes ++ [waits("Future#get()V", [2]), save]), e)
  end

  test "a task that follows others goes on behind their join" do
    {e, nodes} = tasks([1, 3, 5])
    nodes = List.update_at(nodes, 5, &Map.put(&1, "waits_for", [2, 4]))
    save = call("com.x.Repo#save()V", 6)

    assert {[_, {"fork", _}, _, _, {"join", nil}, {"internal", _}, {"flow_final", _}, _, _],
            edges} =
             drawn(straight(nodes ++ [save]), e)

    assert edges == [[0, 1], [1, 2], [1, 3], [1, 7], [2, 4], [3, 4], [4, 5], [5, 6], [7, 8]]
  end

  test "a start under a condition and one in a loop stay steps that say so" do
    {e, [a, b]} = tasks([2])
    save = call("com.x.Repo#save()V", 6)
    b = from(b, [2])
    wait = waits("Future#get()V", [3])
    edge = fn {f, t} -> %{"from" => f, "to" => t} end

    maybe = %{
      straight([%{"kind" => "decision", "line" => 1}, a, b, save, wait])
      | "edges" => Enum.map([{0, 1}, {1, 2}, {2, 3}, {3, 4}, {1, 4}, {4, 5}, {5, 6}], edge)
    }

    {nodes, _} = drawn(maybe, e)
    assert {"internal", "ExecutorService.submit(λ:2) (in parallel)"} in nodes
    refute Enum.any?(nodes, &(elem(&1, 0) in ["fork", "join"]))

    each = %{"kind" => "decision", "for_each" => %{}, "line" => 1}
    ways = [{0, 1}, {1, 2}, {2, 3}, {3, 1}, {1, 4}, {4, 5}]
    loop = %{straight([each, a, b, save]) | "edges" => Enum.map(ways, edge)}
    {nodes, _} = drawn(loop, e)
    assert {"loop", "↻ for each element · several at once"} in nodes
    assert {"internal", "ExecutorService.submit(λ:2)"} in nodes

    plain = put_in(loop, ["nodes", Access.at(1)], %{"kind" => "decision", "line" => 1})
    {nodes, _} = drawn(plain, e)
    assert {"internal", "ExecutorService.submit(λ:2) (in parallel, several at once)"} in nodes
  end

  test "tasks beyond the twelfth stay steps, and the work grows with the method" do
    count = fn n ->
      flow = straight(List.duplicate(call("com.x.Repo#save()V", 1), n))
      step = {:fold, 1, ["run()"], [], [{"run()", "code", {0, 0}, nil}], []}

      graph = %{
        nodes: Map.new([{0, {:initial}}, {n + 1, {:final}} | for(i <- 1..n, do: {i, step})]),
        edges: for(%{"from" => f, "to" => t} <- flow["edges"], do: {f, t, nil}),
        ins: %{}
      }

      nodes = Map.values(Parallel.draw(graph, flow, Enum.to_list(1..n)).nodes)
      assert Enum.count(nodes, &(&1 == {:flow_final})) == 12
      assert Enum.count(nodes, &(&1 == step)) == 12

      assert Enum.count(nodes, &match?({:fold, _, ["run() (in parallel)"], _, _, _}, &1)) ==
               n - 12

      CallCount.total(Parallel, fn -> Parallel.draw(graph, flow, Enum.to_list(1..n)) end)
    end

    assert count.(200) / count.(100) < 2.5
  end

  test "a field read before another is written belongs to the step after both" do
    write = %{"kind" => "write", "class" => "com.x.Svc", "field" => "count", "line" => 2}

    flow =
      straight([%{write | "kind" => "read", "line" => 1}, write, call("com.x.Repo#save()V", 3)])

    assert [_, ["object", _, "count : int", _, _, _, "out"], save, _] =
             Activity.build(method(flow), env(), 10)["nodes"]

    assert ["count : int"] = Enum.at(save, 4)
  end

  test "taking fields and what the source does not say out of the flow grows with the method" do
    read = %{"kind" => "read", "class" => "com.x.Svc", "field" => "count", "line" => 1}
    save = call("com.x.Repo#save()V", 1)

    for nodes <- [&List.duplicate(read, &1), &Enum.flat_map(1..&1, fn _ -> [read, save] end)],
        left_out <- [[], [1]] do
      count = fn n ->
        flow = straight(nodes.(n) ++ [save])
        last = length(flow["nodes"]) - 1
        region = %{"nodes" => Enum.to_list(1..(last - 2)), "handler" => last - 1}
        attributes = %{"steps" => [%{"kind" => "mechanics", "nodes" => left_out}]}
        method = method(%{flow | "regions" => [region]}, attributes)
        CallCount.total(Activity, fn -> Activity.build(method, env(), 10) end)
      end

      assert count.(200) / count.(100) < 2.5
    end
  end

  test "the work for calls with several implementations grows with the calls" do
    env = dispatch_env()

    count = fn n ->
      call = Map.put(call("com.x.Api#run()V", 1), "dispatch", true)
      method = method(straight(List.duplicate(call, n)))

      CallCount.total(Activity, fn ->
        nodes = Activity.build(method, env, 10)["nodes"]
        assert Enum.count(nodes, &(hd(&1) == "decision")) == n
      end)
    end

    assert count.(200) / count.(100) < 2.5
  end

  test "finding the calls that lead on grows with the calls, however long the chains" do
    count = fn n ->
      class = Element.new("unit", "s", "com.x.A", name: "A", layers: ["java"])
      table = Element.new("dataset", "s", "owners", name: "owners")

      methods =
        for i <- 1..n do
          Element.new("function", "s", "com.x.A#m#{i}()V",
            name: "m#{i}()",
            parent: class.id,
            layers: ["java"]
          )
        end

      calls =
        for [a, b] <- Enum.chunk_every(methods, 2, 1, :discard),
            do: SdmapSdk.Link.new("calls", a.id, b.id, %{"order" => 0})

      links = [SdmapSdk.Link.new("writes", List.last(methods).id, table.id) | calls]

      input = %SdmapSdk.Output.Input{
        name: "Demo",
        sources: [%{id: "s", type: "jar", mode: :pinned, snapshot: String.duplicate("a", 64)}],
        elements: Enum.sort_by([class, table | methods], & &1.id),
        links: Enum.sort_by(links, &SdmapSdk.Link.sort_key/1)
      }

      CallCount.total(SdmapWebmap.Uml, fn ->
        for {_, content} <- SdmapWebmap.Uml.files(input), do: IO.iodata_length(content)
      end)
    end

    [once, twice] = for n <- [200, 400], do: count.(n)
    assert twice / once < 2.2
  end

  test "the effects of the methods take room as what each reaches, not as all of them" do
    count = fn n ->
      # Each method calls the one after it in its group of ten and writes its own table.
      ids = for i <- 1..n, do: {"m#{i}", "t#{i}"}

      by_id =
        Map.new(ids, fn {_, t} -> {t, %{Element.new("dataset", "a", t, name: t) | id: t}} end)

      writes = for {m, t} <- ids, do: SdmapSdk.Link.new("writes", m, t)
      calls = for i <- 1..n, rem(i, 10) != 0, do: SdmapSdk.Link.new("calls", "m#{i}", "m#{i + 1}")

      effects = SdmapWebmap.Facts.effects(writes ++ calls, by_id)
      assert {_direct, all, {[], [], []}} = effects.by_method["m1"]
      assert length(SdmapReach.Places.to_list(all)) == 10
      modules = [Activity, SdmapReach.CalleesFirst, SdmapReach.Effects, SdmapReach.Places]

      {CallCount.total(modules, fn -> SdmapWebmap.Facts.effects(writes ++ calls, by_id) end),
       :erts_debug.flat_size(effects.by_method)}
    end

    [{calls, size}, {calls2, size2}] = Enum.map([1_000, 2_000], count)
    assert calls2 < 2.2 * calls
    assert size2 < 2.2 * size
  end
end
