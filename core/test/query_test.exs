# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.QueryTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmCore.Query
  alias SdmSdk.{Element, Link}

  defp el(type, key, opts \\ []), do: Element.new(type, "app", key, opts)

  defp map do
    app = el("artifact", "app")
    pkg = el("package", "com.x", parent: app.id)
    foo = el("class", "com.x.Foo", name: "Foo", parent: pkg.id)
    bean = el("component", "com.x.Foo", name: "Foo")
    run = el("method", "com.x.Foo#run()V", name: "run()", parent: foo.id)
    helper = el("method", "com.x.Foo#helper()V", name: "helper()", parent: foo.id)
    deep = el("method", "com.x.Bar#deep()V", name: "deep()", parent: pkg.id)

    ep =
      el("operation", "http - GET /foo",
        name: "GET /foo",
        attributes: %{"http" => %{"path" => "/foo"}}
      )

    job = el("trigger", "schedule - fixed_rate 5", name: "fixed_rate 5")

    links = [
      Link.new("exposes", run.id, ep.id),
      Link.new("handles", helper.id, job.id),
      Link.new("calls", run.id, helper.id),
      Link.new("calls", helper.id, deep.id),
      Link.new("represents", bean.id, foo.id)
    ]

    {[app, pkg, foo, bean, run, helper, deep, ep, job], links}
  end

  defp keys(page), do: Enum.map(page.items, & &1.key)

  test "find ranks exact matches, then prefixes, then the rest" do
    {elements, _} = map()
    page = Query.find(elements, "foo", [], 50)

    # Within a rank by key, sorted by the bytes of the key.
    assert keys(page) == [
             "com.x.Foo",
             "com.x.Foo",
             "com.x.Foo#helper()V",
             "com.x.Foo#run()V",
             "http - GET /foo"
           ]

    assert %{total: 5, items: [_, _]} = Query.find(elements, "FOO", [], 2)
    assert keys(Query.find(elements, "foo", ["operation"], 50)) == ["http - GET /foo"]
  end

  test "references: id, id prefix, TYPE:KEY, key, name; ambiguous and unknown" do
    {elements, _} = map()
    [_, _, foo, bean | _] = elements

    assert Query.resolve(elements, foo.id) == {:ok, foo}
    assert Query.resolve(elements, binary_part(foo.id, 0, 10)) == {:ok, foo}
    assert Query.resolve(elements, "component:com.x.Foo") == {:ok, bean}
    assert {:ok, %{key: "http - GET /foo"}} = Query.resolve(elements, "GET /foo")
    assert {:ok, %{key: "com.x.Foo#run()V"}} = Query.resolve(elements, "run()")
    assert {:error, {:ambiguous, "com.x.Foo", [_, _]}} = Query.resolve(elements, "com.x.Foo")
    assert {:error, {:not_found, "nope"}} = Query.resolve(elements, "nope")
    assert {:error, {:not_found, "38f4"}} = Query.resolve(elements, "38f4")
  end

  test "show gives the parents and the links by type" do
    {elements, links} = map()
    {:ok, d} = Query.show(elements, links, "com.x.Foo#run()V")
    assert Enum.map(d.ancestors, & &1.key) == ["app", "com.x", "com.x.Foo"]
    assert d.links_out == %{"calls" => 1, "exposes" => 1}
    assert d.links_in == %{}
  end

  test "links walks breadth first, once per element, and cuts to the limit" do
    {elements, links} = map()

    {:ok, _, page} = Query.links(elements, links, "GET /foo", direction: :in, depth: 3)
    assert Enum.map(page.items, & &1.element.key) == ["com.x.Foo#run()V"]

    {:ok, _, page} = Query.links(elements, links, "run()", direction: :out, depth: 3)

    assert Enum.map(page.items, &{&1.depth, &1.link.type, &1.element.key}) ==
             [
               {1, "calls", "com.x.Foo#helper()V"},
               {1, "exposes", "http - GET /foo"},
               {2, "calls", "com.x.Bar#deep()V"},
               {2, "handles", "schedule - fixed_rate 5"}
             ]

    {:ok, _, page} =
      Query.links(elements, links, "helper()", direction: :both, types: ["calls"], limit: 1)

    assert page.total == 2
    assert [%{direction: :in, element: %{key: "com.x.Foo#run()V"}}] = page.items
  end

  test "entries lists the contracts with the methods that realize them" do
    {elements, links} = map()
    page = Query.entries(elements, links, [], 50)

    assert Enum.map(page.items, &{&1.element.key, Enum.map(&1.methods, fn m -> m.key end)}) == [
             {"http - GET /foo", ["com.x.Foo#run()V"]},
             {"schedule - fixed_rate 5", ["com.x.Foo#helper()V"]}
           ]

    assert keys(%{
             items: Enum.map(Query.entries(elements, links, ["trigger"], 50).items, & &1.element)
           }) ==
             ["schedule - fixed_rate 5"]
  end

  property "results do not depend on the order of elements and links" do
    {elements, links} = map()

    check all(
            elements2 <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            links2 <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1)
          ) do
      assert Query.find(elements2, "o", [], 50) == Query.find(elements, "o", [], 50)
      assert Query.entries(elements2, links2, [], 50) == Query.entries(elements, links, [], 50)

      for ref <- ["run()", "helper()", "com.x"], dir <- [:in, :out, :both] do
        opts = [direction: dir, depth: 3]

        assert Query.links(elements2, links2, ref, opts) ==
                 Query.links(elements, links, ref, opts)
      end

      assert Query.show(elements2, links2, "helper()") == Query.show(elements, links, "helper()")
    end
  end
end
