# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliViewTest do
  use ExUnit.Case, async: true

  alias SdmapCli.View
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
