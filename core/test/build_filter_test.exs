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

  # A random map: a tree of elements with random levels (some unknown), and
  # represents links from later to earlier elements, so without circles.
  defp random_map do
    gen all(
          levels <- list_of(member_of(@levels ++ ["unknown"]), min_length: 2, max_length: 25),
          parents <- list_of(integer(0..30), length: length(levels)),
          represents <- list_of({integer(0..30), integer(0..30)}, max_length: 12)
        ) do
      elements =
        levels
        |> Enum.with_index()
        |> Enum.reduce([], fn {level, i}, acc ->
          parent =
            if i == 0, do: nil, else: Enum.at(Enum.reverse(acc), rem(Enum.at(parents, i), i))

          acc ++ [el("e#{i}", level, parent)]
        end)

      n = length(elements)

      links =
        for {a, b} <- represents,
            from = rem(a, n),
            to = rem(b, n),
            from > to,
            uniq: true,
            do: Link.new("represents", Enum.at(elements, from).id, Enum.at(elements, to).id)

      {elements, links}
    end
  end

  property "ranks give what the filter gives at every level" do
    check all({elements, links} <- random_map()) do
      built = %{elements: elements, links: links, ranks: Build.ranks(elements, links, @levels)}

      for level <- @levels do
        {shown, shown_links} = Build.filter(elements, links, @levels, level)
        assert Build.visible(built, @levels, level) == {shown, shown_links}
      end
    end
  end

  property "an index of the whole map at a rank answers like the filtered map" do
    alias SdmCore.Query
    alias SdmCore.Query.Index

    check all({elements, links} <- random_map(), term <- member_of(["e", "e1", "E2", "x"])) do
      ranks = Build.ranks(elements, links, @levels)
      index = Index.new(elements, links, &Map.fetch!(ranks, &1))

      for {level, rank} <- Enum.with_index(@levels) do
        {shown, shown_links} = Build.filter(elements, links, @levels, level)
        at = Index.at(index, rank)
        assert Query.find(at, term, [], 100) == Query.find(shown, term, [], 100)

        for e <- elements do
          assert Query.show(at, [], e.id) == Query.show(shown, shown_links, e.id)

          assert Query.links(at, [], e.key, direction: :both, depth: 3) ==
                   Query.links(shown, shown_links, e.key, direction: :both, depth: 3)
        end
      end

      Index.delete(index)
    end
  end
end
