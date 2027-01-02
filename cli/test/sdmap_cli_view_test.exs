# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliViewTest do
  use ExUnit.Case, async: true

  alias SdmapCli.View
  alias SdmapCore.Query.Dispatched
  alias SdmapSdk.{Element, Link}

  @code %{name: "code", layers: ["java", "spring"], abstractions: []}
  @augmented %{name: "augmented", layers: ["java", "spring"], abstractions: ["spring"]}

  defp el(type, key, access, parent, layers \\ ["java"]) do
    attributes = if access, do: %{"access" => access}, else: %{}

    Element.new(type, "s", key,
      parent: parent && parent.id,
      layers: layers,
      attributes: attributes
    )
  end

  defp map do
    artifact = el("artifact", "app", nil, nil, [])
    pkg = el("namespace", "x", nil, artifact)
    api = el("unit", "x.Api", ["public"], pkg)
    hidden = el("unit", "x.Hidden", [], pkg)
    run = el("function", "x.Api#run()V", ["public"], api)
    helper = el("function", "x.Api#helper()V", ["protected"], api)
    secret = el("function", "x.Api#secret()V", ["private"], api)
    lambda = el("function", "x.Api#lambda$run$0()V", ["private", "synthetic"], api)
    bridge = el("function", "x.Api#bridge()V", ["public", "synthetic", "bridge"], api)
    open = el("function", "x.Hidden#open()V", ["public"], hidden)
    bean = el("component", "x.Api", nil, artifact, ["spring"])

    elements = [artifact, pkg, api, hidden, run, helper, secret, lambda, bridge, open, bean]

    links = [
      Link.new("calls", run.id, lambda.id),
      Link.new("calls", lambda.id, helper.id),
      Link.new("calls", lambda.id, secret.id),
      Link.new("calls", run.id, open.id),
      Link.new("represents", bean.id, api.id)
    ]

    {elements, links}
  end

  defp keys({elements, _links}), do: elements |> Enum.map(& &1.key) |> Enum.sort()

  test "code shows public and protected types and members, without synthetic ones" do
    {elements, links} = map()
    {shown, shown_links} = View.project(elements, links, @code)

    assert keys({shown, shown_links}) ==
             ["app", "x", "x.Api", "x.Api#helper()V", "x.Api#run()V"]

    by_id = Map.new(elements, &{&1.id, &1.key})

    # The call through the lambda reaches the protected helper; the private
    # method and the member of the package-private class stay out.
    assert Enum.map(shown_links, &{&1.type, by_id[&1.from], by_id[&1.to]}) == [
             {"calls", "x.Api#run()V", "x.Api#helper()V"}
           ]
  end

  # run() calls the private plan(), then b(); plan() calls the private
  # step(), then c(); step() calls the interface method d(), found by a
  # heuristic, and plan() again. go() calls d() in a lambda.
  defp private_map do
    pkg = el("namespace", "x", nil, nil)
    api = el("unit", "x.Api", ["public"], pkg)
    fun = fn name, access -> el("function", "x.Api##{name}()V", access, api) end
    [run, b, c, d, go] = Enum.map(~w(run b c d go), &fun.(&1, ["public"]))
    [plan, step] = Enum.map(~w(plan step), &fun.(&1, ["private"]))
    lambda = fun.("lambda$go$0", ["private", "synthetic"])
    table = el("dataset", "orders", nil, nil)
    topic = el("channel", "events", nil, nil)
    call = fn from, to, attributes -> Link.new("calls", from.id, to.id, attributes) end

    links = [
      call.(run, plan, %{"order" => 0}),
      call.(run, b, %{"order" => 1}),
      call.(plan, step, %{"order" => 0}),
      call.(plan, c, %{"order" => 1}),
      call.(step, d, %{"order" => 0, "dispatch" => true, "heuristic" => true}),
      call.(step, plan, %{"order" => 1}),
      call.(go, lambda, %{"order" => 0}),
      call.(lambda, d, %{"order" => 0, "dispatch" => true}),
      Link.new("writes", step.id, table.id, %{"heuristic" => true}),
      Link.new("writes", plan.id, table.id),
      Link.new("reads", step.id, table.id, %{"heuristic" => true}),
      Link.new("reads", run.id, table.id),
      Link.new("listens", plan.id, topic.id),
      Link.new("publishes", lambda.id, topic.id, %{"lines" => [7]})
    ]

    {[pkg, api, run, b, c, d, go, plan, step, lambda, table, topic], links}
  end

  test "calls go on through private functions in the order of the code" do
    {elements, links} = private_map()
    {_shown, shown_links} = View.project(elements, links, @code)
    by_id = Map.new(elements, &{&1.id, &1.key})

    shown =
      for l <- shown_links,
          do: {by_id[l.from], l.type, by_id[l.to], l.attributes}

    # The call of d() keeps what the call from step() says about it, also
    # behind a lambda. What the private functions do, run() and go() do,
    # without the lines of the private code, but run() keeps its own reads
    # link and does not start what plan() listens to.
    assert Enum.sort(shown) == [
             {"x.Api#go()V", "calls", "x.Api#d()V", %{"order" => 0, "dispatch" => true}},
             {"x.Api#go()V", "publishes", "events", %{}},
             {"x.Api#run()V", "calls", "x.Api#b()V", %{"order" => 2}},
             {"x.Api#run()V", "calls", "x.Api#c()V", %{"order" => 1}},
             {"x.Api#run()V", "calls", "x.Api#d()V",
              %{"order" => 0, "dispatch" => true, "heuristic" => true}},
             {"x.Api#run()V", "reads", "orders", %{}},
             {"x.Api#run()V", "writes", "orders", %{}}
           ]
  end

  test "what a private function chooses is chosen where it is called" do
    {elements, links} = private_map()
    nodes = for key <- ["x.Api#b()V", "x.Api#plan()V"], do: %{"kind" => "call", "method" => key}

    elements =
      Enum.map(elements, fn
        %{key: "x.Api#run()V"} = e ->
          put_in(e.attributes["control_flow"], %{"nodes" => nodes, "edges" => []})

        e ->
          e
      end)

    by_id = Map.new(elements, &{&1.id, &1.key})
    choice = %{"node" => 7, "choice" => "c0", "texts" => [1], "of" => 2, "made_at" => [5]}

    writes = fn places ->
      links =
        Enum.map(links, fn l ->
          if l.type == "writes" and by_id[l.from] == "x.Api#plan()V",
            do: %{l | attributes: %{"nodes" => places, "choices" => [choice]}},
            else: l
        end)

      links = Enum.reject(links, &(&1.type == "writes" and by_id[&1.from] == "x.Api#step()V"))
      {_shown, shown} = View.project(elements, links, @code)
      Enum.find(shown, &(&1.type == "writes")).attributes
    end

    # Node 7 is one of plan(): run() calls plan() at its node 1.
    chosen = %{"node" => 1, "choice" => "c0", "texts" => [1], "of" => 2}
    assert %{"nodes" => [1], "choices" => [^chosen]} = writes.([7])
    # Another place of plan() writes each time.
    assert %{"nodes" => [1]} = attributes = writes.([7, 8])
    refute is_map_key(attributes, "choices")
  end

  test "what a private function calls and does stands at the lines of its call" do
    {elements, links} = private_map()

    flow = fn calls ->
      nodes = for {key, line} <- calls, do: %{"kind" => "call", "method" => key, "line" => line}
      %{"nodes" => nodes, "edges" => []}
    end

    elements =
      Enum.map(elements, fn
        %{key: "x.Api#run()V"} = e ->
          put_in(e.attributes["control_flow"], flow.([{"x.Api#plan()V", 3}, {"x.Api#b()V", 4}]))

        %{key: "x.Api#go()V"} = e ->
          put_in(e.attributes["control_flow"], flow.([{"x.Api#lambda$go$0()V", 7}]))

        e ->
          e
      end)

    {_shown, shown_links} = View.project(elements, links, @code)
    by_id = Map.new(elements, &{&1.id, &1.name})
    lines = for l <- shown_links, do: {by_id[l.from], l.type, by_id[l.to], l.attributes["lines"]}

    # So do the nodes, of which the call is the first.
    for l <- shown_links, l.attributes["lines"] != nil, do: assert(l.attributes["nodes"] == [0])

    # run() calls plan() on line 3; its own call and its own link have no
    # such lines. The lambda's line 7 is one of go() too, where it is made.
    assert Enum.sort(lines) == [
             {"x.Api#go()V", "calls", "x.Api#d()V", [7]},
             {"x.Api#go()V", "publishes", "events", [7]},
             {"x.Api#run()V", "calls", "x.Api#b()V", nil},
             {"x.Api#run()V", "calls", "x.Api#c()V", [3]},
             {"x.Api#run()V", "calls", "x.Api#d()V", [3]},
             {"x.Api#run()V", "reads", "orders", nil},
             {"x.Api#run()V", "writes", "orders", [3]}
           ]
  end

  # What the query index knows a dispatched call to reach travels on the
  # links (see `SdmapCore.Query.Dispatched`).
  defp reaching(link, ids),
    do: %{link | attributes: Map.put(link.attributes, "sdmap.reaches", ids)}

  defp reaches(links, by_id) do
    {plain, reaches} = Dispatched.split(links)
    assert Enum.all?(plain, &(not is_map_key(&1.attributes, "sdmap.reaches")))
    Map.new(reaches, fn {{from, to}, ids} -> {{by_id[from], by_id[to]}, ids} end)
  end

  test "a call through hidden functions reaches what the hidden calls reach together" do
    {elements, links} = private_map()
    by_id = Map.new(elements, &{&1.id, &1.key})
    d = Enum.find(elements, &(&1.key == "x.Api#d()V"))
    run = Enum.find(elements, &(&1.key == "x.Api#run()V"))

    marked =
      Enum.map(links, fn
        %Link{type: "calls", attributes: %{"dispatch" => true, "heuristic" => true}} = l ->
          reaching(l, ["m1"])

        %Link{type: "calls", attributes: %{"dispatch" => true}} = l ->
          reaching(l, ["m2"])

        l ->
          l
      end)

    {_shown, shown_links} = View.project(elements, marked, @code)

    assert reaches(shown_links, by_id) == %{
             {"x.Api#run()V", "x.Api#d()V"} => ["m1"],
             {"x.Api#go()V", "x.Api#d()V"} => ["m2"]
           }

    # With a call of its own that is not dispatched, run() reaches d() too.
    own = Link.new("calls", run.id, d.id, %{"order" => 2})
    {_shown, shown_links} = View.project(elements, [own | marked], @code)
    assert reaches(shown_links, by_id)[{"x.Api#run()V", "x.Api#d()V"}] == Enum.sort(["m1", d.id])

    # A hidden call that may reach every method: so may the shown one.
    open = Enum.map(marked, &%{&1 | attributes: Map.delete(&1.attributes, "sdmap.reaches")})
    {_shown, shown_links} = View.project(elements, open, @code)
    assert reaches(shown_links, by_id) == %{}
  end

  test "a hidden function does under a condition what each of its calls does under one" do
    pkg = el("namespace", "x", nil, nil)
    api = el("unit", "x.Api", ["public"], pkg)
    [run, go] = for n <- ~w(run go), do: el("function", "x.Api##{n}()V", ["public"], api)
    [a, b] = for n <- ~w(a b), do: el("function", "x.Api##{n}()V", ["private"], api)
    table = el("dataset", "sql - t", nil, nil)
    elements = [pkg, api, run, go, a, b, table]
    only_if = %{"sdmap.conditional" => true}

    # run() calls a() under a condition, which calls b(), and b() itself as `own` says.
    under? = fn own ->
      links = [
        Link.new("calls", run.id, a.id, Map.put(only_if, "order", 0)),
        Link.new("calls", run.id, b.id, Map.put(own, "order", 1)),
        Link.new("calls", a.id, b.id),
        Link.new("calls", b.id, go.id),
        Link.new("writes", b.id, table.id)
      ]

      {_shown, links} = View.project(elements, links, @code)
      for l <- links, l.from == run.id, do: {l.type, Dispatched.conditional?(l)}
    end

    assert under?.(only_if) == [{"calls", true}, {"writes", true}]
    assert under?.(%{}) == [{"calls", false}, {"writes", false}]
  end

  test "a bean's call reaches what the calls of its methods reach together" do
    pkg = el("namespace", "x", nil, nil)
    api = el("unit", "x.Api", ["public"], pkg)
    port = el("unit", "x.Port", ["public"], pkg)
    one = el("function", "x.Api#one()V", ["public"], api)
    two = el("function", "x.Api#two()V", ["public"], api)
    send = el("function", "x.Port#send()V", ["public"], port)
    bean = el("component", "x.Api", nil, nil, ["spring"])
    elements = [pkg, api, port, one, two, send, bean]
    by_id = Map.new(elements, &{&1.id, &1.key})
    call = &Link.new("calls", &1.id, send.id, %{"dispatch" => true})
    represents = Link.new("represents", bean.id, api.id)

    links = [reaching(call.(one), ["m1"]), reaching(call.(two), ["m2"]), represents]
    {_shown, shown_links} = View.project(elements, links, @augmented)
    assert reaches(shown_links, by_id) == %{{"x.Api", "x.Port#send()V"} => ["m1", "m2"]}

    # One of them may reach every method: so may the bean's call.
    links = [reaching(call.(one), ["m1"]), call.(two), represents]
    {_shown, shown_links} = View.project(elements, links, @augmented)
    assert reaches(shown_links, by_id) == %{}

    # Without a bean in the way, each call keeps its own.
    {_shown, shown_links} = View.project(elements, hd(links) |> List.wrap(), @code)
    assert reaches(shown_links, by_id) == %{{"x.Api#one()V", "x.Port#send()V"} => ["m1"]}
  end

  test "augmented shadows the class by its bean, with the same access rules" do
    {elements, links} = map()
    assert keys(View.project(elements, links, @augmented)) == ["app", "x", "x.Api"]
    {shown, _} = View.project(elements, links, @augmented)
    assert Enum.find(shown, &(&1.key == "x.Api")).type == "component"
  end

  test "select takes the named view, or the first one" do
    views = [@augmented, @code]
    assert View.select(views, nil) == {:ok, @augmented}
    assert View.select(views, "code") == {:ok, @code}
    assert View.select(views, "x") == {:error, "--view must be one of augmented, code"}
  end

  test "the result does not depend on the order of elements and links" do
    :rand.seed(:exsss, {1, 2, 3})

    for {elements, links} <- [map(), private_map()] do
      expected = View.project(elements, links, @code)

      for _ <- 1..25 do
        assert View.project(Enum.shuffle(elements), Enum.shuffle(links), @code) == expected
      end
    end
  end
end
