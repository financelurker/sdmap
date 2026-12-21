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
    {elements, links} = map()
    expected = View.project(elements, links, @code)
    :rand.seed(:exsss, {1, 2, 3})

    for _ <- 1..25 do
      assert View.project(Enum.shuffle(elements), Enum.shuffle(links), @code) == expected
    end
  end
end
