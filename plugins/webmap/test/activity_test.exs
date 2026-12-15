# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.ActivityTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmSdk.Element
  alias SdmWebmap.Activity

  # A bean Svc (number 10, class 1) with a helper (4) and a behaviour (5),
  # a bean Repo (11, class 2) with save() (3), a class Item (6) that is no
  # bean, and a table (7) that the helper reads.
  defp env do
    svc =
      Element.new("class", "s", "com.x.Svc",
        name: "Svc",
        attributes: %{
          "fields" => [
            %{"name" => "repo", "type" => "com.x.Repo"},
            %{"name" => "count", "type" => "int"},
            %{"name" => "entry", "type" => "java.util.Map$Entry"}
          ]
        }
      )

    repo = Element.new("class", "s", "com.x.Repo", name: "Repo")
    item = Element.new("class", "s", "com.x.Item", name: "Item")
    save = Element.new("method", "s", "com.x.Repo#save()V", name: "save()", parent: repo.id)
    helper = Element.new("method", "s", "com.x.Svc#helper()V", name: "helper()", parent: svc.id)
    run = Element.new("method", "s", "com.x.Svc#run()V", name: "run()", parent: svc.id)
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

    %{
      by_key: for(e <- elements, e.type in ["class", "method"], into: %{}, do: {e.key, e}),
      by_id: Map.new(elements, &{&1.id, &1}),
      numbers: Map.new(numbered, fn {e, n} -> {e.id, n} end),
      ids: Map.new(numbered, fn {e, n} -> {n, e.id} end),
      beans: %{1 => 10, 2 => 11},
      behaviours: MapSet.new([run.id]),
      roots: MapSet.new(["com.x"]),
      calls: %{helper.id => [[3, 2, 11]]},
      links: %{4 => [["out", 7, "queries", 0]]}
    }
  end

  defp method(flow, attributes \\ %{}) do
    Element.new("method", "s", "com.x.Svc#m()V",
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

  test "a method without control flow has no activity" do
    assert Activity.build(Element.new("method", "s", "k", attributes: %{}), env(), 10) == nil
  end

  test "calls of other beans and of behaviours are actions; helpers and the JDK fold into one step" do
    flow =
      straight([
        call("com.x.Repo#save()V", 1),
        call("com.x.Svc#helper()V", 2),
        call("java.util.List#add(Ljava/lang/Object;)Z", 3),
        call("java.util.HashMap#<init>()V", 4),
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
                 [["helper()", nil, []], ["List.add()", nil, []], ["new HashMap()", nil, []]]
               ]
             ],
             ["action", 5, "run()", 5, [], [], [nil, []]],
             ["internal", 6, nil, nil, [], [], [["Item.size()"], [], [["Item.size()", nil, []]]]],
             ["final", nil, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil], [3, 4, nil], [4, 5, nil]]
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
             {"internal", nil, [["List.size()"], [], [["List.size()", nil, []]]]},
             {"decision", "isEmpty()", false},
             {"internal", nil, [["List.clear()"], [], [["List.clear()", nil, []]]]},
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
             ["final", nil, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil], [2, 4, nil], [3, 4, nil]]
  end

  test "regions name the nodes they became, lambdas and creations are their own nodes" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("java.util.List#size()I", 1),
        call("java.util.List#clear()V", 2),
        %{"kind" => "call", "method" => "com.x.Svc#lambda$m$0()V", "lambda" => true, "line" => 3},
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
        env(),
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
    assert {nil, [], [], [["…"], [], [["…", nil, []]]]} in texts

    assert {nil, [], [], [["…", "Tool.use()"], [], [["…", nil, []], ["Tool.use()", nil, []]]]} in texts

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
      Element.new("method", "s", "com.x.Svc#deep()V",
        name: "deep()",
        parent: svc.id,
        attributes: flow.([call("com.x.Svc#helper()V", 20)])
      )

    lambda =
      Element.new("method", "s", "com.x.Svc#lambda$run$0()V",
        name: "lambda$run$0()",
        parent: svc.id,
        attributes: flow.([call("com.x.Repo#save()V", 30)])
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

    all = Activity.bean([run], e, 10)
    deep_key = Activity.key(deep, e)
    lambda_key = Activity.key(lambda, e)
    assert deep_key =~ ~r/^~[0-9a-f]{12}$/
    assert Enum.sort(Map.keys(all)) == Enum.sort(["5", "4", deep_key, lambda_key])

    assert [
             _,
             ["internal", 1, _, _, _, _, [["helper()"], _, [["helper()", "4", []]]]],
             lambda_node,
             save,
             _
           ] =
             all["5"]["nodes"]

    assert lambda_node == ["lambda", 2, nil, nil, [], [], [lambda_key, []]]
    assert save == ["action", 3, "RepoBean.save()", 3, [], [], ["repofile", []]]

    assert [_, ["internal", 10, _, _, _, _, [_, _, [["Svc.deep()", ^deep_key, []]]]], _] =
             all["4"]["nodes"]

    assert [_, ["internal", 20, _, _, _, _, [_, _, [["helper()", "4", []]]]], _] =
             all[deep_key]["nodes"]

    assert [_, ["action", 30, "RepoBean.save()", 3, [], [], ["repofile", []]], _] =
             all[lambda_key]["nodes"]

    # The same in any order, and without a bean no helpers.
    assert Activity.bean([run, run], e, 10) == all
    assert Map.keys(Activity.bean([run], e, nil)) == ["5"]
  end

  test "method references are calls of the methods they name; lambda bodies always open" do
    e = env()
    svc = e.by_key["com.x.Svc"]
    save = e.by_key["com.x.Repo#save()V"]

    body =
      Element.new("method", "s", "com.x.Svc#lambda$run$0()V",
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
      |> Map.put(:contracts, %{body.id => ["orders (kafka)"]})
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
    all = Activity.bean([run], e, 10)
    body_key = Activity.key(body, e)
    assert Map.has_key?(all, body_key)

    assert [
             _,
             ["internal", 1, nil, nil, [], [], [["helper()"], ["RepoBean", "owners"], _]],
             ["action", 2, "RepoBean.save()", 3, [], [], ["repofile", []]],
             ["action", 3, "run()", 5, [], [], [nil, []]],
             ["internal", 4, nil, nil, [], [], [["String.trim()"], [], _]],
             ["lambda", 5, nil, nil, [], [], [^body_key, ["orders (kafka)"]]],
             _
           ] = all["5"]["nodes"]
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
        attributes: %{"contract" => %{"technology" => "sql"}}
      )

    remote =
      Element.new("method", "s", "com.x.Svc#remote()V",
        name: "remote()",
        parent: svc.id,
        attributes: %{"control_flow" => straight([])}
      )

    by_id = Map.merge(e.by_id, %{op.id => op, table.id => table, remote.id => remote})

    # The reads of a class and the offer of an operation do not leave; a
    # contract that the output hides is "…".
    links = [
      SdmSdk.Link.new("requests", remote.id, op.id),
      SdmSdk.Link.new("reads", save.id, table.id),
      SdmSdk.Link.new("writes", save.id, String.duplicate("f", 64)),
      SdmSdk.Link.new("reads", remote.id, e.by_key["com.x.Item"].id),
      SdmSdk.Link.new("exposes", remote.id, op.id)
    ]

    contracts = Activity.contracts(links, by_id)
    assert contracts == %{remote.id => ["GET /owners (http)"], save.id => ["owners (sql)", "…"]}

    e =
      %{e | by_key: Map.put(e.by_key, remote.key, remote), by_id: by_id}
      |> Map.put(:contracts, contracts)
      |> Map.put(:files, %{save.id => "repofile"})

    flow =
      straight([
        call("com.x.Repo#save()V", 1),
        %{"kind" => "decision", "condition" => "ok()", "line" => 2},
        call("com.x.Svc#remote()V", 3)
      ])

    # remote() is a helper, but a boundary: no activity of its own.
    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}
    all = Activity.bean([run], e, 10)
    assert Map.keys(all) == ["5"]

    assert [
             _,
             ["action", 1, "RepoBean.save()", 3, [], [], [nil, ["owners (sql)", "…"]]],
             _,
             ["internal", 3, _, _, _, _, [_, _, [["Svc.remote()", nil, ["GET /owners (http)"]]]]],
             _
           ] = all["5"]["nodes"]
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
end
