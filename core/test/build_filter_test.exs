# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.BuildFilterTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmCore.Build
  alias SdmSdk.{Element, Link}

  @levels ["public", "internal", "confidential"]

  defp el(key, visibility, parent \\ nil),
    do: %{Element.new("class", "s", key, parent: parent && parent.id) | visibility: visibility}

  test "hides elements above the level, their descendants, and their links" do
    root = el("root", "public")
    secret = el("secret", "confidential", root)
    child = el("child", "public", secret)
    open = el("open", "internal", root)
    links = [Link.new("references", open.id, child.id), Link.new("references", open.id, root.id)]

    {visible, visible_links} =
      Build.filter([root, secret, child, open], links, @levels, "internal")

    assert Enum.map(visible, & &1.key) == ["root", "open"]
    assert visible_links == [Link.new("references", open.id, root.id)]

    {visible, _} = Build.filter([root, secret, child, open], links, @levels, "public")
    assert Enum.map(visible, & &1.key) == ["root"]
  end

  test "elements with an unknown level are hidden" do
    {visible, _} = Build.filter([el("x", "unknown")], [], @levels, "confidential")
    assert visible == []
  end

  test "hides an element that represents a hidden element, and its children" do
    root = el("root", "public")
    secret = el("secret", "confidential", root)
    open = el("open", "public", root)
    bean = el("bean", "public", root)
    part = el("part", "public", bean)
    other = el("other", "public", root)

    links = [
      Link.new("represents", bean.id, open.id),
      Link.new("represents", bean.id, secret.id),
      Link.new("represents", other.id, open.id)
    ]

    elements = [root, secret, open, bean, part, other]

    {visible, visible_links} = Build.filter(elements, links, @levels, "internal")
    assert Enum.map(visible, & &1.key) == ["root", "open", "other"]
    assert visible_links == [Link.new("represents", other.id, open.id)]

    {visible, _} = Build.filter(elements, links, @levels, "confidential")
    assert length(visible) == 6
  end

  test "hides the whole chain of representers above a hidden element" do
    root = el("root", "public")
    secret = el("secret", "confidential", root)
    bean = el("bean", "public", root)
    service = el("service", "public", root)
    method = el("method", "public", service)

    links = [
      Link.new("represents", bean.id, secret.id),
      Link.new("represents", service.id, bean.id)
    ]

    {visible, visible_links} =
      Build.filter([root, secret, bean, service, method], links, @levels, "internal")

    assert Enum.map(visible, & &1.key) == ["root"]
    assert visible_links == []

    {visible, visible_links} =
      Build.filter([root, secret, bean, service, method], links, @levels, "confidential")

    assert length(visible) == 5
    assert length(visible_links) == 2
  end

  describe "views" do
    defp layered(key, layers), do: %{el(key, "public") | layers: layers}

    test "default views: augmented with all abstractions, then code" do
      class = layered("class", ["java", "spring"])
      bean = layered("bean", ["spring"])
      service = layered("service", ["grpc"])
      table = layered("table", ["database"])

      links = [
        Link.new("represents", bean.id, class.id),
        Link.new("represents", service.id, bean.id)
      ]

      layers = ["database", "grpc", "java", "spring"]

      assert Build.views(nil, [class, bean, service, table], links) == [
               %{name: "augmented", layers: layers, abstractions: ["grpc", "spring"]},
               %{name: "code", layers: layers, abstractions: []}
             ]

      assert Build.views(nil, [class, table], []) == [
               %{name: "code", layers: ["database", "java", "spring"], abstractions: []}
             ]
    end

    test "configured views keep their order and resolve missing layers" do
      class = layered("class", ["java"])

      configured = [
        %{name: "z", layers: ["java"], abstractions: ["spring"], pointer: "/views/0"},
        %{name: "a", layers: nil, abstractions: [], pointer: "/views/1"},
        %{name: "m", layers: nil, abstractions: :all, pointer: "/views/2"}
      ]

      assert Build.views(configured, [class], []) == [
               %{name: "z", layers: ["java"], abstractions: ["spring"]},
               %{name: "a", layers: ["java"], abstractions: []},
               %{name: "m", layers: ["java"], abstractions: []}
             ]
    end
  end

  property "the filter does not depend on the order of elements" do
    root = el("root", "public")
    elements = [root | for(i <- 1..8, do: el("e#{i}", Enum.at(@levels, rem(i, 3)), root))]
    {expected, _} = Build.filter(elements, [], @levels, "internal")

    check all(seed <- integer()) do
      shuffled = Enum.sort_by(elements, &:erlang.phash2({&1.id, seed}))
      {visible, _} = Build.filter(shuffled, [], @levels, "internal")
      assert Enum.sort_by(visible, & &1.id) == Enum.sort_by(expected, & &1.id)
    end
  end
end
