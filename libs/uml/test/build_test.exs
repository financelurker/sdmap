# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.BuildTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmUml.TestHelper

  alias SdmSdk.Link
  alias SdmUml.{Build, Edge, Node}

  doctest SdmUml.Build

  defp find(nodes, name) when is_list(nodes),
    do: Enum.find(nodes, &(&1.name == name)) || flunk("no node #{name}")

  defp find(%Node{children: children}, name), do: find(children, name)

  defp names(nodes), do: Enum.map(nodes, & &1.name)

  defp all_nodes(nodes), do: Enum.flat_map(nodes, &[&1 | all_nodes(&1.children)])

  defp edges(nodes), do: nodes |> all_nodes() |> Enum.flat_map(& &1.edges)

  defp class(package, name, opts \\ []) do
    {attrs, opts} = Keyword.pop(opts, :attributes, %{})
    {parent, opts} = Keyword.pop(opts, :parent, package)

    key =
      if parent.type == "class", do: parent.key <> "$" <> name, else: package.key <> "." <> name

    element(
      "class",
      key,
      Keyword.merge(
        [parent: parent.id, name: name, attributes: Map.merge(%{"kind" => "class"}, attrs)],
        opts
      )
    )
  end

  defp method(class, name, opts \\ []) do
    element("method", class.key <> "#" <> name <> "()",
      parent: class.id,
      name: name <> "()",
      attributes:
        Map.merge(
          %{"access" => ["public"], "parameters" => [], "returns" => "void"},
          Keyword.get(opts, :attributes, %{})
        )
    )
  end

  describe "the sample app" do
    setup do
      {elements, links} = sample_app()
      [roots: Build.build(elements, links)]
    end

    test "is one component with a group per kind of content", %{roots: roots} do
      assert [%Node{kind: :component, name: "sample-app 0.1.0"} = app] = roots

      assert names(app.children) ==
               [
                 "HTTP API",
                 "Code",
                 "Database",
                 "Configuration",
                 "Templates",
                 "Jobs",
                 "Files",
                 "Libraries"
               ]

      assert %Node{kind: :interface, stereotypes: ["interface"], operations: ops} =
               find(app, "HTTP API")

      assert "GET /owners/{id}" in Enum.map(ops, & &1.name)
    end

    test "has a class diagram per package with stereotypes, members and nested classes", %{
      roots: [app]
    } do
      code = find(app, "Code")

      assert names(code.children) == [
               "org.sdm.sample",
               "org.sdm.sample.jobs",
               "org.sdm.sample.owner"
             ]

      owner = find(code, "org.sdm.sample.owner")

      assert names(owner.children) ==
               [
                 "Owner",
                 "Owner.Status",
                 "OwnerApi",
                 "OwnerController",
                 "OwnerRepository",
                 "OwnerService"
               ]

      service = find(owner, "OwnerService")
      assert "service" in service.stereotypes

      assert [
               %{name: "OwnerService", stereotypes: ["create"], parameters: ["OwnerRepository"]}
               | _
             ] = service.operations

      assert %{name: "repository", visibility: "-", type: "OwnerRepository"} =
               hd(service.attributes)

      status = find(owner, "Owner.Status")
      record = find(owner, "Owner")

      assert %Edge{kind: :nesting} =
               Enum.find(
                 owner.edges,
                 &(&1.from == status.id and &1.to == record.id and &1.kind == :nesting)
               )

      api = find(owner, "OwnerApi")

      assert %Edge{labels: ["call", "inject", "use"], heuristic: false} =
               Enum.find(owner.edges, &(&1.from == api.id and &1.to == service.id))

      handler = Enum.find(api.operations, &(&1.name == "ping"))
      assert handler.stereotypes == ["handler"]
    end

    test "draws links between groups in the component diagram", %{roots: [app]} do
      code = find(app, "Code").id
      api = find(app, "HTTP API").id
      templates = find(app, "Templates").id

      assert %Edge{kind: :realization} = Enum.find(app.edges, &(&1.from == code and &1.to == api))

      assert %Edge{labels: ["render"], heuristic: true} =
               Enum.find(app.edges, &(&1.from == code and &1.to == templates))
    end

    test "shows tables, configuration keys, jobs and folders", %{roots: [app]} do
      assert [%Node{kind: :table, name: "owners", attributes: [id | _]}] =
               find(app, "Database").children

      assert %{name: "id", type: "INTEGER", properties: ["PK"]} = id

      assert ["sample.greeting", "sample.page-size", "spring.datasource.password"] ==
               Enum.map(find(app, "Configuration").attributes, & &1.name)

      assert [%{properties: ["cron = 0 0 3 * * *"]}] = find(app, "Jobs").operations

      assert names(find(app, "Files").children) == [
               "static",
               "application.properties",
               "schema.sql"
             ]

      assert names(find(find(app, "Templates"), "owners").children) == ["details.html"]
    end

    test "gives grouping nodes the layers of their contents", %{roots: [app]} do
      assert "spring" in find(app, "Code").layers
      assert find(app, "Database").layers == ["database"]
    end
  end

  test "relates classes by generalization, realization and interface inheritance" do
    artifact = element("artifact", "a.jar")
    package = element("package", "p", parent: artifact.id)
    base = class(package, "Base")
    named = class(package, "Named", attributes: %{"kind" => "interface"})

    titled =
      class(package, "Titled", attributes: %{"kind" => "interface", "interfaces" => ["p.Named"]})

    child =
      class(package, "Child",
        attributes: %{"super" => "p.Base", "interfaces" => ["p.Titled", "java.io.Serializable"]}
      )

    [root] = Build.build([artifact, package, base, named, titled, child], [])
    edges = edges([root]) |> Enum.map(&{&1.from, &1.to, &1.kind}) |> Enum.sort()

    assert edges ==
             Enum.sort([
               {child.id, base.id, :generalization},
               {child.id, titled.id, :realization},
               {titled.id, named.id, :generalization}
             ])
  end

  test "does not draw links inside one node or between roots" do
    a = element("artifact", "a.jar")
    b = element("artifact", "b.jar")
    pa = element("package", "p", parent: a.id)
    pb = element("package", "q", parent: b.id)
    ca = class(pa, "A")
    cb = class(pb, "B")
    m1 = method(ca, "one")
    m2 = method(ca, "two")
    m3 = method(cb, "three")

    roots =
      Build.build([a, b, pa, pb, ca, cb, m1, m2, m3], [
        Link.new("calls", m1.id, m2.id),
        Link.new("calls", m1.id, m3.id)
      ])

    assert edges(roots) == []
  end

  test "merges links of one kind into one edge, heuristic only if all are" do
    a = element("artifact", "a.jar")
    p = element("package", "p", parent: a.id)
    x = class(p, "X")
    y = class(p, "Y")
    mx = method(x, "m")
    my = method(y, "n")

    links = [
      Link.new("calls", mx.id, my.id),
      Link.new("references", x.id, y.id, %{"heuristic" => true}),
      Link.new("calls", x.id, y.id, %{"heuristic" => true})
    ]

    assert [
             %Edge{
               from: from,
               to: to,
               kind: :dependency,
               labels: ["call", "use"],
               heuristic: false
             }
           ] =
             edges(Build.build([a, p, x, y, mx, my], links))

    assert {from, to} == {x.id, y.id}
  end

  test "splits tables by schema file when there are several" do
    a = element("artifact", "a.jar")

    t1 =
      element("db_table", "one.sql#t",
        name: "t",
        parent: a.id,
        attributes: %{"schema_file" => "one.sql"}
      )

    t2 =
      element("db_table", "two.sql#u",
        name: "u",
        parent: a.id,
        attributes: %{"schema_file" => "two.sql"}
      )

    [root] = Build.build([t2, a, t1], [])
    database = find(root, "Database")
    assert names(database.children) == ["one.sql", "two.sql"]
    assert names(find(database, "two.sql").children) == ["u"]
  end

  test "puts elements of unknown types under Other, and other roots in a package" do
    a = element("artifact", "a.jar")
    weird = element("gizmo", "g", parent: a.id)
    loose = element("folder", "docs")
    page = element("page", "docs/index", name: "index", parent: loose.id)

    assert [%Node{name: "a.jar"} = artifact, %Node{kind: :package, name: "docs"} = docs] =
             Build.build([page, weird, loose, a], [])

    assert [%Node{name: "Other", children: [%Node{kind: :artifact, name: "g"}]}] =
             artifact.children

    assert names(docs.children) == ["index"]
  end

  test "names types simply" do
    assert Build.simple_type("int[][]") == "int[][]"
    assert Build.simple_type("Plain") == "Plain"
    assert Build.simple_type(nil) == nil
  end

  property "does not depend on the order of elements and links" do
    {elements, links} = sample_app()
    expected = Build.build(elements, links)

    check all(
            shuffled_elements <- shuffled(elements),
            shuffled_links <- shuffled(links),
            max_runs: 25
          ) do
      assert Build.build(shuffled_elements, shuffled_links) == expected
    end
  end

  defp shuffled(list) do
    list
    |> Enum.map(fn _ -> StreamData.integer() end)
    |> StreamData.fixed_list()
    |> StreamData.map(&sort_by_keys(list, &1))
  end

  defp sort_by_keys(list, keys),
    do: list |> Enum.zip(keys) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
end
