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
