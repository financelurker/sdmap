# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.UmlTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Aspect, Element, Link}

  # A control flow in which each node comes after the one before it.
  defp in_a_row(nodes) do
    nodes = Enum.reject(nodes, &(&1["kind"] == "final")) ++ [%{"kind" => "final"}]

    %{
      "nodes" => nodes,
      "edges" => for(i <- 2..length(nodes)//1, do: %{"from" => i - 2, "to" => i - 1})
    }
  end

  defp input do
    artifact = Element.new("artifact", "s", "artifact", name: "app 1.0")
    pkg = Element.new("namespace", "s", "com.x", parent: artifact.id, layers: ["java"])

    classes =
      for name <- ["A", "B", "C"] do
        Element.new("unit", "s", "com.x." <> name,
          name: name,
          parent: pkg.id,
          layers: ["java"],
          attributes: %{"kind" => "class", "made_up" => ["shown"], "stores" => ["hidden"]}
        )
      end

    [a, b, c] = classes

    run =
      Element.new("function", "s", "com.x.A#run()V",
        name: "run()",
        parent: a.id,
        layers: ["java"]
      )

    lib =
      Element.new("library", "s", "pkg:maven/g/a@1", parent: artifact.id, layers: ["libraries"])

    %SdmapSdk.Output.Input{
      name: "Demo",
      sources: [%{id: "s", type: "jar", mode: :pinned, snapshot: String.duplicate("a", 64)}],
      elements: Enum.sort_by([artifact, pkg, run, lib | classes], & &1.id),
      links:
        Enum.sort_by(
          [
            Link.new("references", run.id, b.id),
            Link.new("extends", c.id, a.id),
            Link.new("references", a.id, lib.id)
          ],
          &Link.sort_key/1
        )
    }
  end

  # The files are the same whether one process makes them or several.
  defp files(input) do
    [files, same] =
      for shared <- [false, true] do
        for {path, content} <- SdmapWebmap.Uml.files(%{input | shared: shared}),
            do: {path, IO.iodata_to_binary(content)}
      end

    assert files == same
    files
  end

  # A structure (`s`) or a class in structures (`k`) by its number.
  defp written(files, kind, number) do
    path = "uml/#{kind}/#{div(number, 4096)}.js"
    {_, [_, items]} = files |> List.keyfind(path, 0) |> elem(1) |> call()
    items["#{number}"]
  end

  # Each file calls one function of SDMAP_UML with JSON arguments.
  defp call(content) do
    [_, function, args] = Regex.run(~r/\ASDMAP_UML\.(\w+)\((.*)\);\n\z/s, content)
    {function, "[#{args}]" |> JSON.decode!() |> with_lists()}
  end

  # The activities of a file with the lists that they name, as the page reads them.
  defp with_lists([h, activities, structures, lists]) when is_list(lists) do
    activities = filled(activities, List.to_tuple(lists))
    if structures == %{}, do: [h, activities], else: [h, activities, structures]
  end

  defp with_lists(args), do: args

  defp filled(%{"s" => n}, lists), do: lists |> elem(n) |> filled(lists)
  defp filled(%{} = map, lists), do: Map.new(map, fn {k, v} -> {k, filled(v, lists)} end)
  defp filled(list, lists) when is_list(list), do: Enum.map(list, &filled(&1, lists))
  defp filled(other, _lists), do: other

  test "what a framework runs for a type is at that type and opens what runs there" do
    base = input()
    find = fn key -> Enum.find(base.elements, &(&1.key == key)) end
    [artifact, run] = Enum.map(["artifact", "com.x.A#run()V"], find)

    check =
      Element.new("function", "s", "com.x.C#check()V",
        name: "check()",
        parent: find.("com.x.C").id
      )

    seen =
      Element.new("dataset", "s", "sql s seen",
        name: "seen",
        parent: artifact.id,
        attributes: %{"contract" => %{"technology" => "sql"}}
      )

    order = %{
      framework: "spring",
      concern: "validation",
      of: "com.x.B",
      name: "Validation of B",
      mechanism: nil
    }

    provided = Aspect.framework_interceptors(artifact, [order], %{})
    validation = Enum.find(provided, &Aspect.provided?/1)

    links = [
      Aspect.intercepts(validation.id, run.id, phase: "before", mechanism: "pipeline"),
      Aspect.intercepts(check.id, validation.id, phase: "before"),
      Aspect.intercepts(validation.id, validation.id, phase: "before"),
      Link.new("reads", check.id, seen.id)
    ]

    files =
      files(%{
        base
        | elements: [check, seen | provided] ++ base.elements,
          links: links ++ base.links
      })

    # Its activity: an action for each code that runs there.
    assert [{"uml/c/" <> _, content}] = Enum.filter(files, &(elem(&1, 0) =~ "uml/c/"))
    assert {"flows", [file, activities]} = call(content)
    [activity] = Map.values(activities)

    {_, search} = List.keyfind(files, "uml/search.js", 0)
    {"search", [%{"entries" => entries} = search]} = call(search)

    number = fn key -> number_of(search, &(Enum.at(&1, 2) == key)) end
    [check_n, type_n, run_n] = Enum.map([check.key, validation.key, run.key], number)

    assert [
             ["initial" | _],
             ["action", nil, "C.check", ^check_n, _, _, [nil, [["seen" | _]]], nil, "code"],
             ["action", nil, "Validation of B", ^type_n, _, _, validation, nil, "framework"],
             ["final" | _]
           ] = activity["nodes"]

    assert [^file, [["seen" | _]]] = validation
    assert activity["aspects"]["within"] == "order not known among 2"

    # The search and the diagram have it at the class B.
    at = for [name, _, _, path | _] <- entries, into: %{}, do: {name, path}
    assert at["Validation of B"] == at["B"]

    elements =
      for {"uml/d/" <> _, content} <- files,
          {"diagram", [_, %{"elements" => elements}]} = call(content),
          reduce: %{},
          do: (all -> Map.merge(all, elements))

    seen_n = number.(seen.key)

    code = fn n, class, name, kind, effect ->
      [n, class, nil, name, kind, nil, [["seen", "sql", "records", "in", effect, nil, seen_n]]]
    end

    check = code.(check_n, number.("com.x.C"), "C.check", "code", 0)
    validation = code.(type_n, type_n, "Validation of B", "framework", 1)
    assert elements["#{run_n}"]["aspects"]["own"] == [[validation, nil], nil]

    # What runs there stands in no known order.
    assert elements["#{type_n}"]["calls"] ==
             [["step", [[check, validation], "order not known among 2"], nil, [], ""]]

    # The class diagram draws what runs there to B, not to A.
    refute Enum.any?(files, fn {_, content} -> content =~ "n2 ..> n0 : intercept" end)
    assert Enum.any?(files, fn {_, content} -> content =~ "n2 ..> n1 : intercept" end)
  end

  test "the file of a table says what the entries do to it, that of an entry what it runs after" do
    base = input()
    [new, paid] = for name <- ["NEW", "PAID"], do: %{"static" => "x.Status##{name}"}
    run = Enum.find(base.elements, &(&1.name == "run()"))
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))

    pay =
      Element.new("operation", "s", "pay",
        name: "POST /pay",
        parent: artifact.id,
        attributes: %{"contract" => %{"technology" => "http"}}
      )

    usage = %{
      "accesses" => [%{"entry" => pay.id, "operations" => ["update"]}],
      "fields" => [
        %{"field" => "status", "changes" => [%{"entry" => pay.id, "from" => new, "to" => paid}]}
      ]
    }

    orders =
      Element.new("dataset", "s", "orders",
        name: "orders",
        parent: artifact.id,
        attributes: %{"usage" => usage, "contract" => %{"technology" => "sql"}}
      )

    needs = [%{"dataset" => orders.id, "field" => "status", "in" => [new]}]
    link = Link.new("exposes", run.id, pay.id, %{"runs_after" => needs})
    files = files(%{base | elements: [pay, orders | base.elements], links: [link | base.links]})

    shown =
      for {"uml/e/" <> _, content} <- files,
          {"element", [n, json]} = call(content),
          json["lifecycle"] != [],
          into: %{},
          do: {json["element"]["name"], {n, json["lifecycle"]}}

    assert %{"orders" => {_, of_orders}, "POST /pay" => {n, of_pay}} = shown

    assert of_orders == [
             ["accesses", [["update", [n, "POST /pay"], [], [], false]], nil],
             ["values of status", [["NEW → PAID", [n, "POST /pay"], [], [], false]], nil]
           ]

    assert [["runs after", [[need, nil, [], [], false]], "the data" <> _]] = of_pay
    assert need == "orders.status = NEW: no entry in the map sets it"
  end

  test "writes the start file, the search index and one file per inner diagram" do
    files = files(input())
    paths = Enum.map(files, &elem(&1, 0))
    {chunks, others} = Enum.split_with(paths, &String.starts_with?(&1, "uml/d/"))
    assert Enum.sort(others) == ["uml/across.json", "uml/map.js", "uml/search.js"]
    assert Enum.all?(chunks, &(&1 =~ ~r"\Auml/d/[0-9a-f]{20}\.js\z"))

    {"map", [map]} = files |> List.keyfind("uml/map.js", 0) |> elem(1) |> call()
    assert map["name"] == "Demo"
    refute Map.has_key?(map, "views") or Map.has_key?(map, "levels")

    diagrams =
      for {"uml/d/" <> _ = path, content} <- files, into: %{} do
        {"diagram", [h, d]} = call(content)
        assert path == "uml/d/#{h}.js"
        {h, d}
      end

    # Every box with an inner diagram has its file, and every file belongs
    # to such a box.
    all = map["roots"] ++ Enum.flat_map(Map.values(diagrams), & &1["boxes"])
    with_inner = for b <- all, b["inner"] != nil, do: b["h"]
    assert Enum.sort(with_inner) == Enum.sort(Map.keys(diagrams))
  end

  test "opens the activity of every method with a control flow from its class, without beans" do
    base = input()

    flow = %{
      "nodes" => [%{"kind" => "initial"}, %{"kind" => "final"}],
      "edges" => [%{"from" => 0, "to" => 1}],
      "regions" => []
    }

    elements =
      Enum.map(base.elements, fn
        %{key: "com.x.A#run()V"} = run -> %{run | attributes: %{"control_flow" => flow}}
        e -> e
      end)

    files = files(%{base | elements: elements})
    a = Enum.find(elements, &(&1.key == "com.x.A"))
    file = "c-" <> binary_part(SdmapSpec.Id.digest(a.id), 0, 20)
    {_, search} = entry_and_box(files, "function", "com.x.A#run()V")
    run = number_of(search, &match?([_, "function", "com.x.A#run()V" | _], &1))

    # Nothing reaches run() from a bean, and still its class's file holds
    # its activity, under its number.
    {"flows", [^file, activities | _]} =
      files |> List.keyfind("uml/c/" <> binary_part(file, 2, 20) <> ".js", 0) |> elem(1) |> call()

    assert Map.keys(activities) == [Integer.to_string(run)]

    # The class's box names the file; the other classes have none.
    boxes =
      for {"uml/d/" <> _, content} <- files,
          {"diagram", [_, d]} = call(content),
          b <- d["boxes"],
          do: b

    assert [^file] = for(b <- boxes, b["cf"] != nil, do: b["cf"])
  end

  # The input with a bean A that represents the class com.x.A and, if
  # `service?`, a gRPC service that represents the bean.
  defp with_representers(service?) do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    a = Enum.find(base.elements, &(&1.key == "com.x.A"))

    bean =
      Element.new("component", "s", "com.x.A",
        name: "A",
        parent: artifact.id,
        layers: ["spring"],
        attributes: %{"framework" => "spring", "stereotypes" => ["service"]}
      )

    service =
      Element.new("component", "s", "grpc:A",
        name: "AService",
        parent: artifact.id,
        layers: ["grpc"]
      )

    {extra, links} =
      if service?,
        do: {[bean, service], [Link.new("represents", service.id, bean.id)]},
        else: {[bean], []}

    %{
      base
      | elements: Enum.sort_by(extra ++ base.elements, & &1.id),
        links:
          Enum.sort_by(
            [Link.new("represents", bean.id, a.id) | links] ++ base.links,
            &Link.sort_key/1
          ),
        views: [%{name: "code", layers: ["java", "libraries", "spring"], abstractions: []}]
    }
  end

  # The search entry of the element with this type and key, and the
  # path of box files of the box that shows the element with that key.
  defp entry_and_box(files, type, key) do
    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    [entry] = for [_, ^type, ^key, path, member] <- search["entries"], do: {path, member}
    {entry, search}
  end

  test "the start file says that some of what the map describes was not read" do
    map = fn attributes ->
      base = input()

      elements =
        for e <- base.elements,
            do: if(e.type == "artifact", do: %{e | attributes: attributes}, else: e)

      {_, content} = %{base | elements: elements} |> files() |> List.keyfind("uml/map.js", 0)
      {"map", [map]} = call(content)
      map
    end

    assert map.(%{"unread" => "incomplete"})["unread"] == true
    refute Map.has_key?(map.(%{}), "unread")
  end

  test "names the artifacts for the search, those of one name with their source" do
    base = input()
    [artifact] = for %{type: "artifact"} = e <- base.elements, do: e

    names = fn others ->
      others =
        for {id, name, source} <- others, do: %{artifact | id: id, name: name, source: source}

      elements = Enum.sort_by(others ++ base.elements, & &1.id)
      files = files(%{base | elements: elements, views: %{}})
      {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
      search["roots"] |> Map.values() |> Enum.sort()
    end

    name = artifact.name
    assert names.([{"other", "other 1.0", "o"}]) == Enum.sort([name, "other 1.0"])

    assert names.([{"sources", name, "sources"}]) ==
             Enum.sort(["#{name} from #{artifact.source}", "#{name} from sources"])
  end

  test "boxes and the panel name what is not known, and a sequence notes it" do
    base = input()

    gap = %{
      "code" => "unresolved_sql",
      "analyzer" => "x",
      "line" => 3,
      "detail" => "it is not known"
    }

    elements =
      for e <- base.elements,
          do:
            if(e.key == "com.x.A#run()V", do: put_in(e.attributes["diagnostics"], [gap]), else: e)

    texts = fn elements ->
      for {_, text} <- files(%{base | elements: elements, views: []}), do: text
    end

    with_gap = Enum.join(texts.(elements))
    assert with_gap =~ ~s("gaps":["line 3: it is not known"])
    assert with_gap =~ ~s("gaps":["run: line 3: it is not known"])
    assert with_gap =~ ~s("gaps":1)
    assert with_gap =~ ~s(["note","line 3: it is not known"])
    refute Enum.join(texts.(base.elements)) =~ ~s("gaps")
  end

  test "an activity has at a call what the called method does for the constants it gets" do
    base = input()
    [b, c] = for name <- ~w(B C), do: Enum.find(base.elements, &(&1.key == "com.x." <> name))
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))

    [removed, saved] =
      for name <- ~w(removed saved) do
        Element.new("dataset", "s", "sql s " <> name,
          name: name,
          parent: artifact.id,
          attributes: %{"contract" => %{"technology" => "sql"}}
        )
      end

    method = fn class, name, flow ->
      Element.new("function", "s", "#{class.key}##{name}",
        name: name,
        parent: class.id,
        attributes: %{"control_flow" => flow}
      )
    end

    [remove, save] = for name <- ["remove()", "save()"], do: method.(c, name, in_a_row([]))
    given = &%{"tests" => %{"parameter" => 0}, &1 => [%{"constant" => "0"}]}
    call = &%{"kind" => "call", "method" => &1.key, "from" => [&2]}

    # finish(b) { if (b) remove(); else save(); } drop() { finish(true); } ask(b) { finish(b); }
    finish =
      method.(b, "finish()", %{
        "nodes" => [
          %{"kind" => "initial"},
          %{"kind" => "decision", "condition" => "b"},
          call.(remove, nil),
          call.(save, nil),
          %{"kind" => "final"}
        ],
        "edges" => [
          %{"from" => 0, "to" => 1},
          %{"from" => 1, "to" => 2, "guard" => "true", "given" => given.("not_in")},
          %{"from" => 1, "to" => 3, "guard" => "false", "given" => given.("in")},
          %{"from" => 2, "to" => 4},
          %{"from" => 3, "to" => 4}
        ]
      })

    for {value, tables} <- [
          {%{"constant" => "1"}, ["removed"]},
          {%{"parameter" => 0}, ["removed", "saved"]}
        ] do
      a = Enum.find(base.elements, &(&1.key == "com.x.A"))
      caller = method.(a, "caller()", in_a_row([%{"kind" => "initial"}, call.(finish, value)]))

      links = [
        Link.new("calls", caller.id, finish.id),
        Link.new("calls", finish.id, remove.id),
        Link.new("calls", finish.id, save.id),
        Link.new("writes", remove.id, removed.id),
        Link.new("writes", save.id, saved.id)
      ]

      elements = [caller, finish, remove, save, removed, saved | base.elements]

      files =
        files(%{
          base
          | elements: Enum.sort_by(elements, & &1.id),
            links: Enum.sort_by(links ++ base.links, &Link.sort_key/1)
        })

      steps =
        for {"uml/c/" <> _, content} <- files,
            {"flows", [_, activities | _]} = call(content),
            {_, %{"nodes" => nodes}} <- activities,
            ["internal" | _] = step <- nodes,
            text = inspect(step, limit: :infinity),
            text =~ "B.finish()",
            do: text

      assert [step] = steps
      assert for(t <- ~w(removed saved), step =~ t, do: t) == tables
    end
  end

  test "gives the page the Maven module of an artifact" do
    base = input()
    maven = %{"pom" => "app/pom.xml", "packaging" => "jar", "built" => true, "profiles" => []}

    elements =
      Enum.map(base.elements, fn
        %{type: "artifact"} = e -> %{e | attributes: Map.put(e.attributes, "maven", maven)}
        e -> e
      end)

    {"map", [map]} =
      files(%{base | elements: elements}) |> List.keyfind("uml/map.js", 0) |> elem(1) |> call()

    assert [%{"attributes" => %{"maven" => ^maven}}] =
             for({_, %{"type" => "artifact"} = e} <- map["elements"], do: e)
  end

  test "says the scope of a dependency and when it holds" do
    base = input()
    [artifact] = for %{type: "artifact"} = e <- base.elements, do: e
    [lib] = for %{type: "library"} = e <- base.elements, do: e
    attributes = %{"scope" => "runtime", "optional" => true, "profiles" => ["pg"]}
    link = Link.new("depends_on", artifact.id, lib.id, attributes)
    files = files(%{base | links: Enum.sort_by([link | base.links], &Link.sort_key/1)})

    assert Enum.any?(files, fn {_path, content} ->
             content =~ ~s|"depends_on (runtime, optional, only with profile pg)"|
           end)
  end

  test "says that a dependency without a scope is optional" do
    base = input()
    [artifact] = for %{type: "artifact"} = e <- base.elements, do: e
    [lib] = for %{type: "library"} = e <- base.elements, do: e
    link = Link.new("depends_on", artifact.id, lib.id, %{"optional" => true})
    files = files(%{base | links: Enum.sort_by([link | base.links], &Link.sort_key/1)})

    assert Enum.any?(files, fn {_path, content} -> content =~ ~s|"depends_on (optional)"| end)
  end

  test "says of a link whether what it stands for is only possible" do
    base = input()

    marked? = fn attributes ->
      links = for l <- base.links, do: %{l | attributes: Map.merge(l.attributes, attributes)}
      Enum.any?(files(%{base | links: links}), &(elem(&1, 1) =~ ~s|"references",1]|))
    end

    refute marked?.(%{})
    assert marked?.(%{"runs" => "possible"})
    assert marked?.(%{"heuristic" => true})
  end

  test "shows only the augmented view, whatever views are configured" do
    input = with_representers(false)
    files = files(input)
    paths = Enum.map(files, &elem(&1, 0))
    assert Enum.all?(paths, &String.starts_with?(&1, "uml/"))
    refute Enum.any?(paths, &String.starts_with?(&1, "uml/v/"))

    # The bean is shown in place of its class; the search finds the class
    # where the bean is.
    {{class_path, 0}, _} = entry_and_box(files, "unit", "com.x.A")
    {{bean_path, 0}, _} = entry_and_box(files, "component", "com.x.A")
    assert class_path == bean_path

    refute Enum.any?(files, fn {_p, content} -> content =~ "elsewhere" or content =~ "#level:" end)
  end

  test "locates the class at the top of a chain of representers" do
    files = files(with_representers(true))
    {{class_path, 0}, _} = entry_and_box(files, "unit", "com.x.A")
    {{service_path, 0}, search} = entry_and_box(files, "component", "grpc:A")
    assert class_path == service_path
    # The bean in the middle lies there too.
    assert [{^service_path, 0}] =
             for([_, "component", "com.x.A", path, m] <- search["entries"], do: {path, m})
  end

  test "writes what offers each contract of the map, for flows into other maps" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    run = Enum.find(base.elements, &(&1.key == "com.x.A#run()V"))

    contract = fn concept, address ->
      attribute = SdmapSpec.Contract.attribute(concept, "http", nil, address)

      Element.new("operation", "s", "http - " <> address,
        name: address,
        parent: artifact.id,
        attributes: %{"contract" => attribute}
      )
    end

    # GET /x is offered by run(); nothing offers GET /y; a table is no
    # contract of a call or message.
    [x, y] = [contract.("call", "GET /x"), contract.("call", "GET /y")]
    table = contract.("data", "orders")

    files =
      files(%{
        base
        | elements: Enum.sort_by([x, y, table | base.elements], & &1.id),
          links: Enum.sort_by([Link.new("exposes", run.id, x.id) | base.links], &Link.sort_key/1)
      })

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end
    across = files |> List.keyfind("uml/across.json", 0) |> elem(1) |> JSON.decode!()

    assert %{
             x.id => [number.(x), [[number.(run), nil, nil, "A.run()", false]]],
             y.id => [number.(y), []]
           } == across
  end

  test "writes the interfaces of a component as ports of its root box" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))

    endpoint =
      Element.new("operation", "s", "http - GET /x",
        name: "GET /x",
        parent: artifact.id,
        layers: ["spring"],
        attributes: %{
          "contract" => %{"technology" => "http"},
          "http" => %{"path" => "/x"},
          "shown_in" => "HTTP API"
        }
      )

    # The API holds the operations that the map serves.
    run = Enum.find(base.elements, &(&1.key == "com.x.A#run()V"))
    serves = Link.new("exposes", run.id, endpoint.id)

    files =
      files(%{
        base
        | elements: Enum.sort_by([endpoint | base.elements], & &1.id),
          links: Enum.sort_by([serves | base.links], &Link.sort_key/1)
      })

    {"map", [map]} = files |> List.keyfind("uml/map.js", 0) |> elem(1) |> call()
    assert [root] = map["roots"]

    assert [%{"kind" => "provided", "layers" => ["spring"], "label" => label} = port] =
             root["ports"]

    assert Enum.at(label, 3) == "HTTP API (1)"
    assert [0, _] = port["at"]

    # The port names the box that holds the endpoints.
    {"diagram", [_, inner]} =
      files |> List.keyfind("uml/d/#{root["h"]}.js", 0) |> elem(1) |> call()

    assert Enum.any?(inner["boxes"], &(&1["h"] == port["h"] and &1["kind"] == "interface"))
    # The part that realizes it has a port of its own where the
    # delegation ends: inner, without a label, for the same interface.
    assert [part] = Enum.filter(inner["boxes"], &Map.has_key?(&1, "ports"))
    assert [%{"inner" => 1, "kind" => "provided"} = own] = part["ports"]
    assert own["h"] == port["h"] and not Map.has_key?(own, "label")
  end

  test "lists each method's calls in order, with lambda bodies inlined, and the methods of entry points" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    a = Enum.find(base.elements, &(&1.key == "com.x.A"))
    b = Enum.find(base.elements, &(&1.key == "com.x.B"))
    run = Enum.find(base.elements, &(&1.key == "com.x.A#run()V"))

    method = fn class, key, name, access ->
      Element.new("function", "s", key,
        name: name,
        parent: class.id,
        layers: ["java"],
        attributes: %{"access" => access}
      )
    end

    x = method.(b, "com.x.B#x()V", "x()", ["public"])
    y = method.(b, "com.x.B#y()V", "y()", ["public"])
    lambda = method.(a, "com.x.A#lambda$run$0()V", "lambda$run$0()", ["private", "synthetic"])

    endpoint =
      Element.new("operation", "s", "http - GET /x", name: "GET /x", parent: artifact.id)

    links = [
      Link.new("calls", run.id, y.id, %{"order" => 1}),
      Link.new("calls", run.id, lambda.id, %{"order" => 0}),
      Link.new("calls", lambda.id, x.id, %{"order" => 0}),
      Link.new("exposes", run.id, endpoint.id)
    ]

    files =
      files(%{
        base
        | elements: Enum.sort_by([x, y, lambda, endpoint | base.elements], & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1)
      })

    elements =
      for {"uml/" <> name, content} <- files,
          name != "across.json",
          {f, [_ | _] = args} = call(content),
          f in ["map", "diagram"],
          reduce: %{} do
        acc -> Map.merge(acc, List.last(args)["elements"] || %{})
      end

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end

    # run calls x (in the lambda body, first), then y; the lambda is not shown.
    assert elements["#{number.(run)}"]["calls"] == [
             [number.(x), number.(b)],
             [number.(y), number.(b)]
           ]

    assert elements["#{number.(run)}"]["class"] == number.(a)
    assert number.(lambda) == nil
    refute Map.has_key?(elements["#{number.(x)}"], "calls")
    assert elements["#{number.(endpoint)}"]["entry"] == [[number.(run), number.(a)]]
  end

  test "a call of a class that is no bean names the class where it leads on to something shown" do
    base = input()

    [artifact, a, b, c, run] =
      for k <- ["artifact", "com.x.A", "com.x.B", "com.x.C", "com.x.A#run()V"],
          do: Enum.find(base.elements, &(&1.key == k))

    method = fn class, name ->
      Element.new("function", "s", "#{class.key}##{name}()V",
        name: name,
        parent: class.id,
        layers: ["java"],
        attributes: %{"access" => ["public"]}
      )
    end

    bean =
      Element.new("component", "s", "c", name: "CBean", parent: artifact.id, layers: ["spring"])

    table = Element.new("dataset", "s", "owners", name: "owners", parent: artifact.id)
    [far, back, store, trim, loop] = for n <- ~w(far back store trim loop), do: method.(b, n)
    save = method.(c, "save")

    # far and back call each other, and back calls the bean; loop calls only itself.
    links =
      for(
        {m, i} <- Enum.with_index([trim, far, store, loop]),
        do: Link.new("calls", run.id, m.id, %{"order" => i})
      ) ++
        [
          Link.new("calls", far.id, back.id, %{"order" => 0}),
          Link.new("calls", back.id, far.id, %{"order" => 0}),
          Link.new("calls", back.id, save.id, %{"order" => 1}),
          Link.new("calls", loop.id, loop.id, %{"order" => 0}),
          Link.new("writes", store.id, table.id),
          Link.new("represents", bean.id, c.id)
        ]

    files =
      files(%{
        base
        | elements:
            Enum.sort_by(
              [bean, table, far, back, store, trim, loop, save | base.elements],
              & &1.id
            ),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1)
      })

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end

    elements =
      for {"uml/d/" <> _, content} <- files, {_, [_, d]} = call(content), reduce: %{} do
        acc -> Map.merge(acc, d["elements"])
      end

    calls = &elements["#{number.(&1)}"]["calls"]
    n = number.(b)

    assert calls.(run) == [
             [number.(trim), n],
             [number.(far), n, n],
             [number.(store), n, n],
             [number.(loop), n]
           ]

    assert calls.(far) == [[number.(back), n, n]]
    assert calls.(back) == [[number.(far), n, n], [number.(save), number.(c), number.(bean)]]
    assert elements["#{number.(run)}"]["class"] == number.(a)
  end

  test "code in parallel is a part each, with what the method waits for" do
    input = input()
    run = Enum.find(input.elements, &(&1.key == "com.x.A#run()V"))
    b = Enum.find(input.elements, &(&1.key == "com.x.B"))

    [x, y, z] =
      methods =
      for n <- ~w(x y z),
          do: Element.new("function", "s", "com.x.B##{n}()V", name: n <> "()", parent: b.id)

    call = &Map.merge(%{"kind" => "call", "method" => &1}, &2)
    start = &call.("pool", %{"parallel" => true, "from" => [%{"node" => &1}]})

    nodes = [
      %{"kind" => "initial"},
      call.(x.key, %{"lambda" => true}),
      start.(1),
      call.(y.key, %{}),
      call.("get", %{"waits_for" => [2]}),
      call.(z.key, %{})
    ]

    flow = in_a_row(nodes)
    run = %{run | attributes: %{"control_flow" => flow}}

    calls =
      for {m, i} <- Enum.with_index(methods), do: Link.new("calls", run.id, m.id, %{"order" => i})

    others = Enum.reject(input.elements, &(&1.id == run.id))
    files = files(%{input | elements: [run | methods] ++ others, links: calls ++ input.links})

    {"search", [index]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(index, &(hd(&1) == e.name)) end

    elements =
      for {"uml/d/" <> _, content} <- files, {_, [_, d]} = call(content), reduce: %{} do
        acc -> Map.merge(acc, d["elements"])
      end

    [n_x, n_y, n_z, n_b] = Enum.map([x, y, z, b], number)

    assert elements["#{number.(run)}"]["calls"] == [
             ["frame", "par", [["in parallel", [[n_x, n_b]]], ["meanwhile", [[n_y, n_b]]]]],
             ["note", "waits for x()"],
             [n_z, n_b]
           ]
  end

  test "a request whose answer the method does not wait for stands beside its next steps" do
    input = input()
    run = Enum.find(input.elements, &(&1.key == "com.x.A#run()V"))
    b = Enum.find(input.elements, &(&1.key == "com.x.B"))
    next = Element.new("function", "s", "com.x.B#next()V", name: "next()", parent: b.id)
    ask = Element.new("operation", "s", "grpc - S/Ask", name: "S/Ask")

    nodes = for key <- ["stub", next.key], do: %{"kind" => "call", "method" => key}
    flow = in_a_row([%{"kind" => "initial"} | nodes])
    run = %{run | attributes: %{"control_flow" => flow}}
    others = Enum.reject(input.elements, &(&1.id == run.id))

    links = [
      Link.new("calls", run.id, next.id, %{"order" => 0}),
      Link.new("requests", run.id, ask.id, %{"nodes" => [1], "synchronous" => false})
    ]

    text =
      files(%{input | elements: [run, next, ask | others], links: links ++ input.links})
      |> Enum.map_join(fn {name, content} -> if name =~ "uml/d/", do: content, else: "" end)

    assert text =~ ~s(["frame","par",[["in parallel")
    assert text =~ ~s(["meanwhile")
  end

  test "a dispatched call has what intercepts each target, or of the method called" do
    input = input()

    [a, b, c, run] =
      for k <- ["A", "B", "C", "A#run()V"],
          do: Enum.find(input.elements, &(&1.key == "com.x." <> k))

    method = fn class, name, access ->
      Element.new("function", "s", "#{class.key}##{name}()V",
        name: "#{class.name}.#{name}()",
        parent: class.id,
        layers: ["java"],
        attributes: %{"access" => access}
      )
    end

    go = method.(b, "go", ["abstract"])
    save = method.(b, "save", ["abstract"])
    in_a = method.(a, "go", [])
    in_c = method.(c, "go", [])
    log = method.(c, "log", [])

    nodes =
      for m <- [go, save], do: %{"kind" => "call", "method" => m.key, "dispatch" => true}

    flow = in_a_row([%{"kind" => "initial"} | nodes])
    run = %{run | attributes: %{"access" => ["public"], "control_flow" => flow}}
    intercepts = &SdmapSdk.Aspect.intercepts(log.id, &1.id, phase: "before", mechanism: "weaving")

    links = [
      Link.new("calls", run.id, go.id, %{"order" => 0, "dispatch" => true}),
      Link.new("calls", run.id, save.id, %{"order" => 1, "dispatch" => true}),
      Link.new("implements", in_a.id, go.id),
      Link.new("implements", in_c.id, go.id)
    ]

    others = Enum.reject(input.elements, &(&1.id == run.id))

    orders =
      Element.new("dataset", "s", "sql s orders",
        name: "orders",
        attributes: %{"contract" => %{"technology" => "sql"}}
      )

    elements = [run, go, save, in_a, in_c, log, orders | others]

    calls = fn links ->
      files = files(%{input | elements: elements, links: links ++ input.links})
      {"search", [index]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
      number = fn e -> number_of(index, &(hd(&1) == e.name)) end

      elements =
        for {"uml/d/" <> _, content} <- files, {_, [_, d]} = call(content), reduce: %{} do
          acc -> Map.merge(acc, d["elements"])
        end

      {elements["#{number.(run)}"], number}
    end

    writes = Link.new("writes", save.id, orders.id)
    {json, number} = calls.([writes, intercepts.(in_c), intercepts.(save) | links])
    [n_a, n_c] = Enum.map([a, c], number)
    place = [[[number.(log), n_c, nil, "C.C.log", "code", nil, []], nil], nil]

    assert json["calls"] == [
             [
               "alt",
               "B.B.go()",
               [[number.(in_a), n_a], [number.(in_c), n_c]],
               ["A", "C"],
               [nil, place]
             ],
             ["alt", "B.B.save()", [], [], [place], number.(save)]
           ]

    refute Map.has_key?(json, "aspects")

    # What a method without a target does stands at its call.
    n = number.(save)
    assert [[^n, [["orders", "sql" | _]]]] = json["effects"]

    # Without aspects, an alt is as before.
    {json, _number} = calls.(links)
    assert [["alt", _, [_, _], ["A", "C"]], ["alt", _, [], [], nil, _]] = json["calls"]

    # What the method itself writes at a call is at whichever target runs,
    # and at a call that something intercepts.
    base = with_representers(false)
    elements = Enum.uniq_by(elements ++ base.elements, & &1.id)
    links = [intercepts.(save) | links] ++ base.links

    for {node, count} <- [{1, 2}, {2, 1}] do
      own = Link.new("writes", run.id, orders.id, %{"nodes" => [node]})
      views = [%{name: "all", layers: ["java", "spring"], abstractions: ["spring"]}]
      files = files(%{base | elements: elements, links: [own | links], views: views})

      written =
        for {"uml/f/" <> _, content} <- files,
            {"flows", [_, flows]} = call(content),
            {_, flow} <- flows,
            step <- flow["nodes"],
            inspect(step) =~ ~s(["orders", "sql"),
            do: step

      assert length(written) == count
    end
  end

  test "a step that something intercepts has it beside its calls or what it does" do
    input = input()

    [a, b, run] =
      for key <- ["com.x.A", "com.x.B", "com.x.A#run()V"],
          do: Enum.find(input.elements, &(&1.key == key))

    [go, log] =
      for name <- ~w(go log) do
        Element.new("function", "s", "com.x.B##{name}()V",
          name: "B#{name}",
          parent: b.id,
          layers: ["java"]
        )
      end

    nodes = [
      %{"kind" => "initial"},
      %{"kind" => "write", "class" => a.key, "field" => "total"},
      %{"kind" => "call", "method" => go.key}
    ]

    run = %{run | attributes: %{"control_flow" => in_a_row(nodes)}}

    at = fn node, more ->
      SdmapSdk.Aspect.intercepts(
        log.id,
        run.id,
        [mechanism: "weaving", scope: %{"nodes" => [node]}] ++ more
      )
    end

    links = [
      Link.new("calls", run.id, go.id),
      at.(1, phase: "before"),
      at.(2, phase: "around", proceeds: "possible")
    ]

    others = Enum.reject(input.elements, &(&1.id == run.id))
    files = files(%{input | elements: [run, go, log | others], links: links ++ input.links})
    {"search", [index]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(index, &(hd(&1) == e.name)) end

    elements =
      for {"uml/d/" <> _, content} <- files, {_, [_, d]} = call(content), reduce: %{} do
        acc -> Map.merge(acc, d["elements"])
      end

    [n_go, n_log, n_b] = Enum.map([go, log, b], number)
    log = &[n_log, n_b, nil, "B.Blog", "code", &1, []]

    assert elements["#{number.(run)}"]["calls"] == [
             ["step", [[log.(nil), nil], nil], "write A.total", [], ""],
             [
               "step",
               [[[log.("may not proceed"), [nil]]], nil],
               "B.go() (possible)",
               [[n_go, n_b]],
               " (possible)"
             ]
           ]
  end

  test "a place names the code there, and that code where it goes on to the place" do
    input = input()

    [a, b, run] =
      for key <- ["com.x.A", "com.x.B", "com.x.A#run()V"],
          do: Enum.find(input.elements, &(&1.key == key))

    method = &Element.new("function", "s", "com.x.#{&1}()V", [name: &1, layers: ["java"]] ++ &2)
    log = method.("B#log", parent: b.id)
    call = method.("A#call", parent: a.id)
    key = &%{"kind" => "call", "method" => &1}

    round =
      method.("B#round",
        parent: b.id,
        attributes: %{
          "control_flow" =>
            in_a_row([%{"kind" => "initial"}, key.(log.key), key.("x.P#go()V"), key.(log.key)]),
          "steps" => [%{"layer" => "spring", "kind" => "proceed", "nodes" => [2]}]
        }
      )

    late = method.("B#late", parent: b.id)
    ahead = method.("B#ahead", parent: b.id)

    intercepts =
      &SdmapSdk.Aspect.intercepts(&1.id, run.id, [mechanism: "weaving", phase: &2] ++ &3)

    links = [
      Link.new("calls", call.id, run.id),
      Link.new("calls", round.id, log.id),
      intercepts.(round, "around", []),
      intercepts.(late, "after", []),
      SdmapSdk.Aspect.intercepts(ahead.id, late.id, mechanism: "weaving", phase: "before")
    ]

    files =
      files(%{
        input
        | elements: [log, call, round, late, ahead | input.elements],
          links: links ++ input.links
      })

    {"search", [index]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(index, &(hd(&1) == e.name)) end

    elements =
      for {"uml/d/" <> _, content} <- files, {_, [_, d]} = call(content), reduce: %{} do
        acc -> Map.merge(acc, d["elements"])
      end

    [n_run, n_log, n_round, n_late, n_ahead] = Enum.map([run, log, round, late, ahead], number)
    [n_a, n_b] = Enum.map([a, b], number)

    assert elements["#{n_round}"]["calls"] ==
             [[n_log, n_b], ["proceed", [[n_run, n_a]], 1], [n_log, n_b]]

    # What intercepts late is a step before it.
    code = fn n, name -> [n, n_b, nil, "B." <> name, "code", nil, []] end
    late = [code.(n_ahead, "B#ahead"), code.(n_late, "B#late")]
    place = [[[code.(n_round, "B#round"), [nil | late]]], nil]
    assert elements["#{n_run}"]["aspects"]["own"] == place
    assert elements["#{number.(call)}"]["aspects"]["calls"] == [[n_run | place]]
  end

  test "a run of calls that prepare a message is one prepare step" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    b = Enum.find(base.elements, &(&1.key == "com.x.B"))
    run = Enum.find(base.elements, &(&1.key == "com.x.A#run()V"))

    method = fn class, key, name ->
      Element.new("function", "s", key, name: name, parent: class.id, layers: ["java"])
    end

    # B stands in for the generated message class: it has newBuilder().
    new = method.(b, "com.x.B#newBuilder()Lcom/x/B$Builder;", "newBuilder()")
    set = method.(b, "com.x.B$Builder#setName(Ljava/lang/String;)Lcom/x/B$Builder;", "setName()")
    build = method.(b, "com.x.B$Builder#build()Lcom/x/B;", "build()")
    y = method.(b, "com.x.B#y()V", "y()")

    data_type =
      Element.new("data_type", "s", "grpc x.B",
        name: "Hello",
        parent: artifact.id,
        attributes: %{"java" => %{"class" => "com.x.B", "builder" => "com.x.B$Builder"}}
      )

    links =
      [new, set, build, y]
      |> Enum.with_index()
      |> Enum.map(fn {m, i} -> Link.new("calls", run.id, m.id, %{"order" => i}) end)

    files =
      files(%{
        base
        | elements: Enum.sort_by([new, set, build, y, data_type | base.elements], & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1)
      })

    elements =
      for {"uml/" <> name, content} <- files,
          name != "across.json",
          {f, [_ | _] = args} = call(content),
          f in ["map", "diagram"],
          reduce: %{} do
        acc -> Map.merge(acc, List.last(args)["elements"] || %{})
      end

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end

    assert elements["#{number.(run)}"]["calls"] == [
             ["prepare", "Prepare Hello"],
             [number.(y), number.(b)]
           ]
  end

  test "a call that makes a request is a request step that leads to its handler" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    b = Enum.find(base.elements, &(&1.key == "com.x.B"))
    c = Enum.find(base.elements, &(&1.key == "com.x.C"))
    run = Enum.find(base.elements, &(&1.key == "com.x.A#run()V"))
    address = "shop.v1.Pricing/GetQuote"

    stub =
      Element.new("function", "s", "com.g.PricingStub#getQuote(Lshop/Basket;)Lshop/Quote;",
        name: "getQuote(Basket)",
        attributes: %{"grpc" => %{"role" => "stub", "address" => address}}
      )

    y = Element.new("function", "s", "com.x.B#y()V", name: "y()", parent: b.id, layers: ["java"])

    handler =
      Element.new("function", "s", "com.x.C#getQuote(Lshop/Basket;)V",
        name: "getQuote(Basket)",
        parent: c.id,
        layers: ["java"]
      )

    contract =
      Element.new("operation", "s", "grpc " <> address,
        name: address,
        parent: artifact.id,
        attributes: %{
          "contract" => %{"technology" => "grpc", "address" => address},
          "short_name" => "Pricing/GetQuote"
        }
      )

    message = fn key, name ->
      Element.new("data_type", "s", key, name: name, parent: artifact.id)
    end

    event =
      Element.new("channel", "s", "spring-events com.x.Shipped",
        name: "Shipped",
        parent: artifact.id
      )

    lambda =
      Element.new("function", "s", c.key <> "#lambda$start$0()V",
        name: "lambda$start$0()",
        parent: c.id,
        layers: ["java"],
        attributes: %{"access" => ["private", "synthetic"]}
      )

    basket = message.("grpc shop.v1.Basket", "Basket")
    reply = message.("grpc shop.v1.Quote", "Quote")

    nodes = [
      %{"kind" => "call", "method" => stub.key, "line" => 3},
      %{"kind" => "call", "method" => y.key, "line" => 4}
    ]

    run = put_in(run.attributes["control_flow"], in_a_row(nodes))

    links = [
      Link.new("calls", run.id, y.id, %{"order" => 1}),
      Link.new("requests", run.id, contract.id),
      Link.new("exposes", handler.id, contract.id),
      Link.new("carries", contract.id, basket.id, %{"role" => "request"}),
      Link.new("carries", contract.id, reply.id, %{"role" => "response"})
    ]

    others = Enum.reject(base.elements, &(&1.id == run.id))

    built = fn links ->
      files =
        files(%{
          base
          | elements:
              Enum.sort_by(
                [run, stub, y, handler, lambda, contract, event, basket, reply | others],
                & &1.id
              ),
            links: Enum.sort_by(links ++ base.links, &Link.sort_key/1)
        })

      elements =
        for {"uml/" <> name, content} <- files,
            name != "across.json",
            {f, [_ | _] = args} = call(content),
            f in ["map", "diagram"],
            reduce: %{} do
          acc -> Map.merge(acc, List.last(args)["elements"] || %{})
        end

      {files, elements}
    end

    {files, elements} = built.(links)
    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end

    # The stub call is the request, in its place; no lane for the stub.
    assert elements["#{number.(run)}"]["calls"] == [
             [
               "request",
               "grpc Pricing/GetQuote (Basket)",
               "Quote",
               [[number.(handler), number.(c)]]
             ],
             [number.(y), number.(b)]
           ]

    # The event that `y()` publishes for `run()` stands behind this call.
    sends = Link.new("publishes", run.id, event.id, %{"lines" => [4], "nodes" => [1]})
    {_files, elements} = built.([sends | links])

    assert [["request" | _], [y_number, _], ["request", sent | _]] =
             elements["#{number.(run)}"]["calls"]

    assert y_number == number.(y)
    assert sent =~ "Shipped"

    # Without a handler in the map, the request names its contracts and
    # whether it sends a message, by which the page finds where it goes on
    # in other maps; the event sends one.
    {_files, elements} =
      built.([sends | Enum.reject(links, &(&1.type == "exposes"))])

    assert [
             [
               "request",
               "grpc Pricing/GetQuote (Basket)",
               "Quote",
               [],
               nil,
               [contract_n],
               false,
               false,
               "no provider in the map"
             ],
             [_, _],
             ["request", _, "", [], nil, [event_n], true, true, "no listener in the map"]
           ] = elements["#{number.(run)}"]["calls"]

    assert contract_n == number.(contract)
    assert event_n == number.(event)

    # A listener that may not receive the message is marked.
    listens = Link.new("listens", handler.id, contract.id, %{"heuristic" => true})

    {_files, elements} =
      built.([listens | Enum.reject(links, &(&1.type == "exposes" and &1.from == handler.id))])

    assert [["request", _, _, [_], [" (possible)"]], _] = elements["#{number.(run)}"]["calls"]

    # The page shows no lambda: one that listens stands for the method around it.
    listens = [
      Link.new("calls", handler.id, lambda.id, %{"order" => 0}),
      Link.new("listens", lambda.id, event.id)
    ]

    {_files, elements} = built.(listens ++ [sends | links])

    # Nobody takes the event at once: nothing comes back.
    assert ["request", _, "", [[handler_number, _]], nil, [], true, true] =
             List.last(elements["#{number.(run)}"]["calls"])

    assert handler_number == number.(handler)

    # One that runs before `y()` goes on answers.
    at_once = Link.new("listens", lambda.id, event.id, %{"synchronous" => true})
    {_files, elements} = built.([hd(listens), at_once, sends | links])

    assert ["request", _, "", [[^handler_number, _]]] =
             List.last(elements["#{number.(run)}"]["calls"])

    # Each of two gets the event: no choice of one of them. Their order is only known where
    # the map gives it.
    for {first, second, known} <- [
          {%{}, %{}, "listeners in any order"},
          {%{"precedence" => 2}, %{"precedence" => 1}, ""}
        ] do
      at_once = fn m, more ->
        Link.new("listens", m.id, event.id, Map.put(more, "synchronous", true))
      end

      {_files, elements} =
        built.([at_once.(handler, first), at_once.(y, second), sends | links])

      assert ["request", _, "", handlers, nil, [], true, false, [[^known, [0, 1]]]] =
               List.last(elements["#{number.(run)}"]["calls"])

      assert length(handlers) == 2
      if known == "", do: assert(hd(hd(handlers)) == number.(y))
    end

    # What waits for the end of a transaction says so, and the sender whether one begins with it.
    late = %{"synchronous" => true, "phase" => "after_commit"}

    round =
      Link.new("intercepts", handler.id, run.id, %{"phase" => "around", "transaction" => %{}})

    {_files, elements} = built.([Link.new("listens", y.id, event.id, late), round, sends | links])
    page = elements["#{number.(run)}"]

    assert ["request", _, "", [_], [" (after commit)"], [], true, _, true, [true]] =
             Enum.at(page["calls"], -2)

    assert ["ended", [["once", ["behind", said, [_, _], " (after commit)", _, [], ""]]]] =
             List.last(page["calls"])

    assert said =~ "Shipped"
    assert page["aspects"]["transaction"] == "joins"

    # A method that a request runs comes without one: the page knows what the listener does.
    for {fallback, without} <- [{true, ""}, {false, false}] do
      only = Map.merge(late, %{"fallback" => fallback, "runs" => "possible"})
      {_files, elements} = built.([Link.new("listens", y.id, event.id, only), sends | links])

      assert [["request", _, _, _, _, _, true, _, true, [^without]]] =
               Enum.take(elements["#{number.(run)}"]["calls"], -1)
    end
  end

  test "the end of a transaction is that of a lambda with which the code begins one" do
    link = Link.new("calls", "a", "b", %{"transaction" => %{}})
    assert SdmapUml.Sequence.begins([link]) == %{{"a", "b"} => :joins}

    base = input()
    unit = Enum.find(base.elements, &(&1.key == "com.x.A"))
    event = Element.new("channel", "s", "spring-events Sent", name: "Sent", parent: unit.parent)

    op =
      Element.new("operation", "s", "http - POST /send", name: "POST /send", parent: unit.parent)

    method = fn name, keys, access ->
      nodes = for key <- keys, do: %{"kind" => "call", "method" => key, "line" => 1}
      last = length(nodes) + 1

      flow = %{
        "nodes" => [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "return"}],
        "edges" => for(i <- 1..last, do: %{"from" => i - 1, "to" => i}),
        "regions" => [],
        "truncated" => false
      }

      Element.new("function", "s", "com.x.A##{name}()V",
        name: name <> "()",
        parent: unit.id,
        layers: ["java"],
        attributes: %{"access" => access, "control_flow" => flow}
      )
    end

    send = method.("send", ["com.x.Events#publish()V"], ["public"])
    lambda = method.("lambda$0", [send.key], ["synthetic"])
    outer = method.("outer", [lambda.key, send.key], ["public"])
    on = method.("on", [], ["public"])

    links = [
      Link.new("exposes", outer.id, op.id),
      Link.new("calls", outer.id, lambda.id, %{"order" => 0, "transaction" => %{}}),
      Link.new("calls", outer.id, send.id, %{"order" => 1}),
      Link.new("calls", lambda.id, send.id, %{"order" => 0}),
      Link.new("publishes", send.id, event.id, %{"nodes" => [1]}),
      Link.new("listens", on.id, event.id, %{"phase" => "after_commit", "fallback" => false})
    ]

    elements = base.elements ++ [event, op, send, lambda, outer, on]
    files = files(%{base | elements: elements, links: base.links ++ links})
    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end

    [calls] =
      for {"uml/" <> name, content} <- files,
          name != "across.json",
          {"diagram", args} <- [call(content)],
          %{"calls" => calls} <- [List.last(args)["elements"]["#{number.(outer)}"]],
          uniq: true,
          do: calls

    # Within the lambda the listener runs at its end; behind it, there is no transaction.
    sender = number.(send)
    heard = number.(on)

    assert [
             ["transaction", "joins", [[^sender | _], ["ended", [["once", row]]]]],
             [^sender | _],
             ["outside"]
           ] = calls

    assert ["behind", _, [^heard | _], " (after commit)" | _] = row
  end

  test "a dispatched call of an extension point lists the methods it may reach" do
    base = input()
    b = Enum.find(base.elements, &(&1.key == "com.x.B"))
    c = Enum.find(base.elements, &(&1.key == "com.x.C"))
    run = Enum.find(base.elements, &(&1.key == "com.x.A#run()V"))

    method = fn class, name, access ->
      Element.new("function", "s", class.key <> "#" <> name <> "()V",
        name: name <> "()",
        parent: class.id,
        layers: ["java"],
        attributes: %{"access" => access}
      )
    end

    # B.go is abstract: C.go implements it. B.stop is abstract and has no
    # implementation; C.plain is overridable, but nothing overrides it.
    go = method.(b, "go", ["public", "abstract"])
    c_go = method.(c, "go", ["public"])
    stop = method.(b, "stop", ["public", "abstract"])
    plain = method.(c, "plain", ["public"])

    links = [
      Link.new("calls", run.id, go.id, %{"order" => 0, "dispatch" => true}),
      Link.new("calls", run.id, stop.id, %{"order" => 1, "dispatch" => true}),
      Link.new("calls", run.id, plain.id, %{"order" => 2, "dispatch" => true}),
      Link.new("implements", c_go.id, go.id)
    ]

    files =
      files(%{
        base
        | elements: Enum.sort_by([go, c_go, stop, plain | base.elements], & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1)
      })

    elements =
      for {"uml/" <> name, content} <- files,
          name != "across.json",
          {f, [_ | _] = args} = call(content),
          f in ["map", "diagram"],
          reduce: %{} do
        acc -> Map.merge(acc, List.last(args)["elements"] || %{})
      end

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end

    assert elements["#{number.(run)}"]["calls"] == [
             ["alt", "B.go()", [[number.(c_go), number.(c)]]],
             ["alt", "B.stop()", [], [], nil, number.(stop)],
             [number.(plain), number.(c)]
           ]
  end

  test "a dispatched call is an alt at each place that makes it, and on this for the object's class" do
    base = input()
    a = Enum.find(base.elements, &(&1.key == "com.x.A"))
    b = Enum.find(base.elements, &(&1.key == "com.x.B"))
    c = Enum.find(base.elements, &(&1.key == "com.x.C"))
    c = %{c | attributes: Map.put(c.attributes, "super", "com.x.B")}
    others = Enum.reject(base.elements, &(&1.key in ["com.x.A#run()V", "com.x.C"]))

    method = fn class, name, nodes ->
      Element.new("function", "s", class.key <> "#" <> name <> "()V",
        name: name <> "()",
        parent: class.id,
        layers: ["java"],
        attributes: %{
          "access" => ["public"],
          "control_flow" => in_a_row(nodes)
        }
      )
    end

    # A.run calls header() of a B twice; B.render calls it on this. C
    # extends B and overrides header().
    call = %{"kind" => "call", "method" => "com.x.B#header()V", "dispatch" => true}
    run = method.(a, "run", [call, call])
    render = method.(b, "render", [Map.put(call, "this", true)])
    header = method.(b, "header", [])
    c_header = method.(c, "header", [])

    links = [
      Link.new("calls", run.id, header.id, %{"order" => 0, "dispatch" => true}),
      Link.new("calls", render.id, header.id, %{"order" => 0, "dispatch" => true}),
      Link.new("overrides", c_header.id, header.id)
    ]

    files =
      files(%{
        base
        | elements: Enum.sort_by([c, run, render, header, c_header | others], & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1)
      })

    elements =
      for {"uml/" <> name, content} <- files,
          name != "across.json",
          {f, [_ | _] = args} = call(content),
          f in ["map", "diagram"],
          reduce: %{} do
        acc -> Map.merge(acc, List.last(args)["elements"] || %{})
      end

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end

    alt = [
      "alt",
      "B.header()",
      [[number.(header), number.(b)], [number.(c_header), number.(c)]],
      ["B", "C"]
    ]

    assert elements["#{number.(run)}"]["calls"] == [alt, alt]
    assert elements["#{number.(render)}"]["calls"] == [alt]

    assert elements["#{number.(render)}"]["calls_on"] == %{
             "#{number.(c)}" => [["alt", "B.header()", [[number.(c_header), number.(c)]], ["C"]]]
           }
  end

  test "a routine of a database is a step by its name, and does what it writes" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    a = Enum.find(base.elements, &(&1.key == "com.x.A"))

    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "call", "method" => "jdbc", "line" => 3},
        %{"kind" => "final"}
      ],
      "edges" => [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 2}],
      "regions" => [],
      "truncated" => false
    }

    run =
      Element.new("function", "s", "com.x.A#old()V",
        name: "old()",
        parent: a.id,
        layers: ["java"],
        attributes: %{"access" => ["public"], "control_flow" => flow}
      )

    [routine, call, table] =
      for {type, key} <- [{"db_routine", "shop.old"}, {"operation", "sql old"}, {"dataset", "t"}],
          do: Element.new(type, "s", key, name: key, parent: artifact.id)

    links = [
      Link.new("requests", run.id, call.id, %{"nodes" => [1]}),
      Link.new("exposes", routine.id, call.id),
      Link.new("writes", routine.id, table.id)
    ]

    files =
      files(%{
        base
        | elements: Enum.sort_by([run, routine, call, table | base.elements], & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1)
      })

    found =
      for {"uml/d/" <> _, content} <- files,
          {_kind, [_, %{"elements" => all}]} <- [call(content)],
          {n, e} <- all,
          into: %{},
          do: {e["key"], {String.to_integer(n), e["calls"]}}

    {n, calls} = found["shop.old"]
    assert [["access", "data access", [["t", nil, _, "out" | _]]]] = calls
    assert {_, [["request", _, _, [[^n, ^n]]]]} = found["com.x.A#old()V"]

    assert ["sql old → shop.old"] =
             for({"uml/c/" <> _, c} <- files, {_, [_, all | _]} <- [call(c)], do: all)
             |> Enum.flat_map(&Map.values/1)
             |> Enum.flat_map(& &1["nodes"])
             |> Enum.flat_map(fn [_, _, text | _] -> [text] end)
             |> Enum.filter(&(is_binary(&1) and &1 =~ "shop.old"))
  end

  test "a call to an operation of the map names the parameters of the method that serves it" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    [a, b] = for k <- ["com.x.A", "com.x.B"], do: Enum.find(base.elements, &(&1.key == k))

    method = fn class, key, name, attributes ->
      Element.new("function", "s", key,
        name: name,
        parent: class.id,
        layers: ["java"],
        attributes: Map.merge(%{"access" => ["public"]}, attributes)
      )
    end

    flow = %{
      "nodes" => [%{"kind" => "initial"}, %{"kind" => "final"}],
      "edges" => [%{"from" => 0, "to" => 1}],
      "regions" => [],
      "truncated" => false
    }

    serve = method.(a, "com.x.A#serve()V", "serve()", %{"control_flow" => flow})
    # y() takes an A: the call of its operation shows A as its parameters.
    y =
      method.(b, "com.x.B#y()V", "y()", %{"parameters" => ["com.x.A"], "parameter_names" => ["a"]})

    bean =
      Element.new("component", "s", a.key, name: "A", parent: artifact.id, layers: ["spring"])

    entry = Element.new("operation", "s", "http - GET /a", name: "GET /a", parent: artifact.id)
    remote = Element.new("operation", "s", "http - POST /y", name: "POST /y", parent: artifact.id)

    links = [
      Link.new("represents", bean.id, a.id),
      Link.new("exposes", serve.id, entry.id),
      Link.new("requests", serve.id, remote.id),
      Link.new("exposes", y.id, remote.id)
    ]

    files =
      files(%{
        base
        | elements: Enum.sort_by([serve, y, bean, entry, remote | base.elements], & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1)
      })

    assert [{"flows", [_, activities, %{} = structures]}] =
             for({"uml/f/" <> _, content} <- files, do: call(content))

    key = "method:" <> y.id

    assert [["POST /y", nil, "call", "out", 8, ^key | _]] =
             Enum.flat_map(Map.values(activities), & &1["effects"])

    assert ["y", [_, _, _, _, [_ | _]]] = written(files, "s", structures[key])
  end

  test "the methods behind a contract are there with their effects and when they run" do
    base = input()

    [artifact, run, b, c] =
      for k <- ["artifact", "com.x.A#run()V", "com.x.B", "com.x.C"],
          do: Enum.find(base.elements, &(&1.key == k))

    channel = &Element.new("channel", "s", "spring_event " <> &1, name: &1, parent: artifact.id)
    [paid, sent] = for name <- ~w(Paid Sent), do: channel.(name)
    table = Element.new("dataset", "s", "sql bills", name: "bills", parent: artifact.id)

    [bill, tell] =
      for {class, name} <- [{b, "bill"}, {c, "tell"}],
          do:
            Element.new("function", "s", "#{class.key}##{name}()V",
              name: name <> "()",
              parent: class.id,
              layers: ["java"]
            )

    links = [
      Link.new("publishes", run.id, paid.id),
      Link.new("listens", bill.id, paid.id, %{"phase" => "after_commit"}),
      Link.new("listens", tell.id, paid.id, %{"synchronous" => true, "condition" => "#paid"}),
      Link.new("writes", bill.id, table.id),
      Link.new("publishes", bill.id, sent.id)
    ]

    files =
      files(%{
        base
        | elements: Enum.sort_by([paid, sent, table, bill, tell | base.elements], & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1),
          views: [%{name: "all", layers: ["java", "libraries"], abstractions: []}]
      })

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end

    assert {"effects", [effects, _keys, [[nil, places, []]], behind]} =
             files |> List.keyfind("uml/effects.js", 0) |> elem(1) |> call()

    assert Enum.sort(for i <- places, do: hd(Enum.at(effects, i))) == ["Sent", "bills"]

    # The one with a condition is only possible, and does nothing of its own.
    assert behind == %{
             "#{number.(paid)}" => [
               [number.(bill), 0, "after commit", 0],
               [number.(tell), 2, "if #paid", nil]
             ],
             "#{number.(sent)}" => []
           }
  end

  test "generated code is no bean, and the search leaves its parts out" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    [a, b] = for k <- ["com.x.A", "com.x.B"], do: Enum.find(base.elements, &(&1.key == k))

    stub =
      Element.new("unit", "s", "com.x.B$Stub",
        name: "B.Stub",
        parent: b.id,
        layers: ["java"],
        attributes: %{"kind" => "class"}
      )

    make =
      Element.new("function", "s", "com.x.B#make()V",
        name: "make()",
        parent: b.id,
        layers: ["java"],
        attributes: %{"access" => ["public", "static"]}
      )

    serve =
      Element.new("function", "s", "com.x.A#serve()V",
        name: "serve()",
        parent: a.id,
        layers: ["java"],
        attributes: %{
          "access" => ["public"],
          "control_flow" => %{
            "nodes" => [
              %{"kind" => "initial"},
              %{"kind" => "call", "method" => "com.x.B#make()V", "line" => 3},
              %{"kind" => "final"}
            ],
            "edges" => [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 2}],
            "regions" => [],
            "truncated" => false
          }
        }
      )

    bean =
      Element.new("component", "s", "com.x.A",
        name: "A",
        parent: artifact.id,
        layers: ["spring"],
        attributes: %{"framework" => "spring", "stereotypes" => ["service"]}
      )

    generated =
      Element.new("component", "s", "x descriptors",
        name: "gRPC generated code",
        parent: artifact.id,
        layers: ["setup"],
        attributes: %{"setup" => %{"kind" => "descriptors"}}
      )

    links = [
      Link.new("represents", bean.id, a.id),
      Link.new("represents", generated.id, b.id),
      Link.new("calls", serve.id, make.id, %{"order" => 0})
    ]

    layers = ["java", "libraries", "spring", "setup"]

    files =
      files(%{
        base
        | elements: Enum.sort_by([stub, make, serve, bean, generated | base.elements], & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1),
          views: [%{name: "all", layers: layers, abstractions: ["spring", "setup"]}]
      })

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn key -> number_of(search, &(Enum.at(&1, 2) == key)) end

    # The parts of the generated class are not listed, the class is.
    assert Enum.sort(search["unlisted"]) ==
             Enum.sort([number.("com.x.B$Stub"), number.("com.x.B#make()V")])

    refute number.("com.x.B") in search["unlisted"]

    # The call of the generated code is no call of a bean: its step does
    # not name the setup box.
    [flows] = for {"uml/f/" <> _, content} <- files, {"flows", [_, f]} = call(content), do: f
    labels = for {_, flow} <- flows, node <- flow["nodes"], label = Enum.at(node, 2), do: label
    assert "make()" in labels
    refute Enum.any?(labels, &String.contains?(&1, "gRPC generated code"))
  end

  test "writes the behaviours and state of beans, with what their flows need" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    a = Enum.find(base.elements, &(&1.key == "com.x.A"))

    b = %{
      Enum.find(base.elements, &(&1.key == "com.x.B"))
      | attributes: %{"kind" => "class", "fields" => [%{"name" => "f", "type" => "int"}]}
    }

    method = fn class, key, name, attributes ->
      Element.new("function", "s", key,
        name: name,
        parent: class.id,
        layers: ["java"],
        attributes: Map.merge(%{"access" => ["public"]}, attributes)
      )
    end

    flow = fn nodes, edges ->
      %{
        "nodes" => nodes,
        "edges" => for({f, t} <- edges, do: %{"from" => f, "to" => t}),
        "regions" => [],
        "truncated" => false
      }
    end

    call = fn key, line -> %{"kind" => "call", "method" => key, "line" => line} end

    serve =
      method.(a, "com.x.A#serve()V", "serve()", %{
        "control_flow" =>
          flow.(
            [%{"kind" => "initial"}, call.("com.x.A#work()V", 3), %{"kind" => "final"}],
            [{0, 1}, {1, 2}]
          )
      })

    work =
      method.(a, "com.x.A#work()V", "work()", %{
        "control_flow" =>
          flow.(
            [
              %{"kind" => "initial"},
              call.("com.x.A#helper()V", 5),
              call.("com.x.B#x()V", 6),
              call.("com.x.B#getF()I", 7),
              %{"kind" => "return", "line" => 8},
              %{"kind" => "final"}
            ],
            [{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 5}]
          )
      })

    helper = method.(a, "com.x.A#helper()V", "helper()", %{"access" => ["private"]})
    # x() takes an A: the map draws the structure of its parameter.
    x =
      method.(b, "com.x.B#x()V", "x()", %{
        "parameters" => ["com.x.A"],
        "parameter_names" => ["a"]
      })

    get_f =
      method.(b, "com.x.B#getF()I", "getF()", %{
        "property" => %{"name" => "f", "access" => "read"}
      })

    bean = fn class ->
      Element.new("component", "s", class.key,
        name: class.name,
        parent: artifact.id,
        layers: ["spring"],
        attributes: %{"framework" => "spring", "stereotypes" => ["service"]}
      )
    end

    bean_a = bean.(a)
    bean_b = bean.(b)

    endpoint =
      Element.new("operation", "s", "http - GET /x", name: "GET /x", parent: artifact.id)

    # The endpoint takes a request whose structure the map knows.
    request =
      Element.new("data_type", "s", "grpc x.Req",
        name: "Req",
        parent: artifact.id,
        layers: ["grpc"],
        attributes: %{
          "grpc" => %{
            "kind" => "message",
            "name" => "x.Req",
            "fields" => [%{"name" => "id", "type" => "string", "number" => 1}]
          }
        }
      )

    links = [
      Link.new("carries", endpoint.id, request.id, %{"role" => "request"}),
      Link.new("represents", bean_a.id, a.id),
      Link.new("represents", bean_b.id, b.id),
      Link.new("exposes", serve.id, endpoint.id),
      Link.new("calls", serve.id, work.id, %{"order" => 0}),
      Link.new("calls", work.id, helper.id, %{"order" => 0}),
      Link.new("calls", helper.id, x.id, %{"order" => 0}),
      Link.new("calls", helper.id, get_f.id, %{"order" => 1})
    ]

    all = ["java", "libraries", "spring"]
    others = Enum.reject(base.elements, &(&1.id == b.id))

    files =
      files(%{
        base
        | elements:
            Enum.sort_by(
              [b, serve, work, helper, x, get_f, bean_a, bean_b, endpoint, request | others],
              & &1.id
            ),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1),
          views: [
            %{name: "spring", layers: all, abstractions: ["spring"]},
            %{name: "code", layers: all, abstractions: []}
          ]
      })

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()

    number = fn e ->
      number_of(search, &(Enum.at(&1, 2) == e.key and Enum.at(&1, 1) == e.type))
    end

    diagrams =
      for {"uml/d/" <> _, content} <- files, {"diagram", [_, d]} = call(content), do: d

    boxes = for d <- diagrams, box <- d["boxes"], do: box
    box_a = Enum.find(boxes, &(&1["element"] == number.(bean_a)))

    # The part that holds A's bean leads its port of the endpoint's
    # interface to A, from its border, ending at A's ball once that shows;
    # A leads its own port on to the request beside it.
    assert [part] = Enum.filter(boxes, &(Map.has_key?(&1, "feeds") and &1["inner"] != nil))
    assert [["provided", 0, an, [x0, _ | _] = points, [_gx, gy]]] = part["feeds"]
    assert an == number.(bean_a)
    [ix, _, _, _, scale] = part["inner"]
    assert x0 == -ix * scale
    assert rem(length(points), 2) == 0
    assert List.last(points) == gy

    assert [%{"kind" => "provided", "bean" => 1, "inner" => 1, "at" => [0, py]}] = box_a["ports"]
    assert [["provided", 0, rn, [0, ^py | _]]] = box_a["feeds"]
    assert rn == number.(request)
    box_b = Enum.find(boxes, &(&1["element"] == number.(bean_b)))

    # The method that serves the entry and the operations, by name; the helper and the getter are
    # no behaviours. B's getter is its state.
    names =
      for [_, _, _, _, line, kind, [], _ports] <- box_a["behaviours"]["items"],
          do: {Enum.at(line, 3), kind}

    assert names == [{"serve()", "operation"}, {"work()", "operation"}]

    # The request the endpoint takes starts serve(): it is left of the
    # bean in place of the endpoint, with the number of its structure and a
    # port on serve(); A uses nothing on the right.
    assert [_x, _y, _w, _h, "Triggers", [contract]] = box_a["regions"]["left"]

    assert [_, _, _, _, rn, "Req", nil, "message", "control", 1, 0, [0], 0, rs] = contract

    assert ["Req", req_n] = written(files, "s", rs)

    assert rn == number.(request)
    assert box_a["regions"]["right"] == nil
    assert [_, _] = box_a["frame"]

    assert [[_, _, _, _, _, _, _, [[0, _y]]], [_, _, _, _, _, _, _, []]] =
             box_a["behaviours"]["items"]

    assert [_, _, _, _, line, "operation", [], _] = hd(box_b["behaviours"]["items"])
    assert Enum.at(line, 3) == "x(A)"
    assert [_, _] = box_b["state"]
    refute Map.has_key?(box_a, "state")

    d = Enum.find(diagrams, fn d -> Enum.any?(d["boxes"], &(&1 == box_a)) end)
    elements = d["elements"]

    # The request beside the bean is in the file, in place of the endpoint
    # it stands for. The method that serves the entry and the bean's helper
    # are in the file, for the flows; the helper's calls name B's bean, and
    # its getter call is a read of B's field f.
    assert elements["#{number.(request)}"]["type"] == "data_type"
    refute Map.has_key?(elements, "#{number.(endpoint)}")

    assert elements["#{number.(serve)}"]["calls"] == [
             [number.(work), number.(a), number.(bean_a)]
           ]

    assert elements["#{number.(helper)}"]["calls"] == [
             [number.(x), number.(b), number.(bean_b)],
             ["get", "f", number.(b), number.(bean_b)]
           ]

    assert number.(get_f) == nil
    # Names that the flows show are listed only if the file does not hold
    # their elements.
    assert Enum.all?(Map.keys(d["names"] || %{}), &(not Map.has_key?(elements, &1)))

    # A's activities are in a file of its own, by method; B has none.
    assert box_a["flows"] == 1
    refute Map.has_key?(box_b, "flows")
    {"map", [map]} = files |> List.keyfind("uml/map.js", 0) |> elem(1) |> call()
    assert map["activities"] == true

    assert {"flows", [h, activities, structures]} =
             files |> List.keyfind("uml/f/#{box_a["h"]}.js", 0) |> elem(1) |> call()

    assert h == box_a["h"]

    # serve() takes the request in on its frame, by its number; the file
    # names its structure.
    assert activities["#{number.(serve)}"]["messages"] == [
             ["Req", nil, "message", "in", 0, "grpc x.Req", number.(request)]
           ]

    assert structures == %{"grpc x.Req" => rs}

    assert written(files, "k", req_n) ==
             ["message", "Req", ["id: string"], number.(request), []]

    assert Map.keys(activities) == Enum.sort(["#{number.(serve)}", "#{number.(work)}"])

    # A method with a structure is named by its signature and points to
    # its structure, a class diagram with the method on top. All structures
    # share a file, as do their classes, each written once.
    assert %{"label" => "x(a: A)", "structure" => xs} = elements["#{number.(x)}"]

    assert for(
             {"uml/" <> <<k, "/", f::binary>>, _} when k in ~c"ks" <- files,
             do: <<k, f::binary>>
           ) == ["k0.js", "s0.js"]

    # A is shown as its bean in this view, so the box names the bean.
    x_n = number.(x)

    assert ["x", ["parameters", "x", ["a: A"], ^x_n, [[a_box, 0, "a 1"]]]] =
             written(files, "s", xs)

    assert [_, "A", _, a_n, []] = written(files, "k", a_box)
    assert a_n == number.(bean_a)

    # The data flow of each data element, and where a class is used, in
    # a file of its own, listed in the map.
    flow = fn e ->
      {"element", [n, json]} =
        files |> List.keyfind("uml/e/#{number.(e)}.js", 0) |> elem(1) |> call()

      assert n == number.(e)
      json
    end

    assert map["element_files"] ==
             Enum.sort([number.(request), number.(endpoint), number.(bean_a)])

    req_flow = flow.(request)
    assert req_flow["element"]["name"] == "Req"
    assert req_flow["produced"] == []

    # The entry and the last step, each a place in the lists of the file.
    assert req_flow["consumed"] == [["exposes", 0, 0]]
    assert req_flow["names"] == [[number.(endpoint), "GET /x"], [number.(serve), "serve()"]]
    assert req_flow["steps"] == [[1, nil, 0]]
    assert req_flow["limit"] == nil
    assert flow.(endpoint)["consumed"] == req_flow["consumed"]
    assert flow.(bean_a)["used_in"] == a_box
    {"used", [users]} = files |> List.keyfind("uml/used.js", 0) |> elem(1) |> call()
    assert users == [[number.(x), "x(a: A)", [a_box]]]
    assert flow.(request)["used_in"] == nil

    # A method without one has neither.
    refute Map.has_key?(elements["#{number.(work)}"], "structure")
    refute Map.has_key?(elements["#{number.(work)}"], "label")

    # serve() calls the bean's own behaviour work(); work() calls its
    # helper (an internal step that reaches B), B's x() and B's getter,
    # whose read of f stays an object node, as no action follows.
    assert activities["#{number.(serve)}"]["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             ["action", 3, "work()", number.(work), [], [], [box_a["h"], []]],
             ["final", nil, nil, nil, [], [], nil]
           ]

    w = activities["#{number.(work)}"]

    assert w["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             [
               "internal",
               5,
               nil,
               nil,
               [],
               [],
               [["helper()"], ["B"], [["helper()", nil, [], "no code"]], []]
             ],
             ["action", 6, "B.x()", number.(x), [], [], [nil, []]],
             # The read of the field goes into the return that ends the path.
             ["return", 8, nil, nil, ["f : int"], [], nil]
           ]

    assert w["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil]]
    assert w["params"] == []
    assert w["result"] == nil
  end

  test "marks the port that many contracts share, on a bus, and the frames of what a bean uses" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    a = Enum.find(base.elements, &(&1.key == "com.x.A"))

    on =
      Element.new("function", "s", "com.x.A#on()V",
        name: "on()",
        parent: a.id,
        layers: ["java"],
        attributes: %{"access" => ["public"]}
      )

    topics =
      for i <- 1..8,
          do:
            Element.new("channel", "s", "kafka - t#{i}",
              name: "t#{i}",
              parent: artifact.id,
              attributes: %{
                "contract" => SdmapSpec.Contract.attribute("message", "kafka", nil, "t#{i}")
              }
            )

    bean =
      Element.new("component", "s", a.key,
        name: a.name,
        parent: artifact.id,
        layers: ["spring"],
        attributes: %{"framework" => "spring", "stereotypes" => ["component"]}
      )

    links =
      [Link.new("represents", bean.id, a.id)] ++
        Enum.map(topics, &Link.new("listens", on.id, &1.id)) ++
        Enum.map(Enum.take(topics, 2), &Link.new("publishes", on.id, &1.id))

    all = ["java", "libraries", "spring"]

    files =
      files(%{
        base
        | elements: Enum.sort_by([on, bean | topics] ++ base.elements, & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1),
          views: [
            %{name: "spring", layers: all, abstractions: ["spring"]},
            %{name: "code", layers: all, abstractions: []}
          ]
      })

    boxes =
      for {"uml/d/" <> _, content} <- files,
          {"diagram", [_, d]} = call(content),
          box <- d["boxes"],
          box["behaviours"],
          do: box

    assert [[_, _, _, _, _, _, _, ports]] = hd(boxes)["behaviours"]["items"]
    # All eight topics come in through one port in the middle, on a bus.
    assert length(ports) == 8
    assert Enum.all?(ports, &match?([_, _, 1], &1))
    assert ports |> Enum.map(&Enum.at(&1, 1)) |> Enum.uniq() |> length() == 1

    # The two that it publishes to lie in one frame, with a line into it.
    assert [_, _, _, _, "Uses & effects", [t1, t2], [frame]] = hd(boxes)["regions"]["right"]
    assert Enum.map([t1, t2], &Enum.at(&1, 5)) == ["t1", "t2"]
    assert [x, y, _w, h, "Uses & effects", [0], 2, [[lane, at], [x, at]]] = frame
    assert lane < x and at > y and at < y + h
  end

  test "a link to a gRPC method in several namespaces goes to the one shown" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    a = Enum.find(base.elements, &(&1.key == "com.x.A"))
    old_run = Enum.find(base.elements, &(&1.key == "com.x.A#run()V"))

    run = %{
      old_run
      | attributes: %{
          "access" => ["public"],
          "control_flow" => %{
            "nodes" => [%{"kind" => "initial"}, %{"kind" => "final"}],
            "edges" => [%{"from" => 0, "to" => 1}],
            "regions" => [],
            "truncated" => false
          }
        }
    }

    bean =
      Element.new("component", "s", "com.x.A",
        name: "A",
        parent: artifact.id,
        layers: ["spring"],
        attributes: %{"framework" => "spring", "stereotypes" => ["service"]}
      )

    ops =
      for namespace <- ["shop", "shop-eu"] do
        Element.new("operation", "s", "grpc #{namespace} g.Pricing/GetQuote",
          name: "g.Pricing/GetQuote",
          parent: artifact.id,
          layers: ["spring"],
          attributes: %{
            "contract" => %{"technology" => "grpc", "namespace" => namespace},
            "short_name" => "Pricing/GetQuote"
          }
        )
      end

    # The map shows the operation of the first id; run() requests the other.
    [shown, other] = Enum.sort_by(ops, & &1.id)

    links = [
      Link.new("represents", bean.id, a.id),
      Link.new("requests", run.id, other.id, %{"heuristic" => true})
    ]

    files =
      files(%{
        base
        | elements:
            Enum.sort_by(ops ++ [bean, run | List.delete(base.elements, old_run)], & &1.id),
          links: Enum.sort_by(links ++ base.links, &Link.sort_key/1),
          views: [
            %{name: "all", layers: ["java", "libraries", "spring"], abstractions: ["spring"]}
          ]
      })

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn key -> number_of(search, &(Enum.at(&1, 2) == key)) end

    elements =
      for {"uml/" <> name, content} <- files,
          name != "across.json",
          {_, args} = call(content),
          arg <- args,
          is_map(arg),
          {n, e} <- Map.get(arg, "elements", %{}),
          into: %{},
          do: {String.to_integer(n), e}

    assert number.(other.key) == nil
    links = elements[number.("com.x.A#run()V")]["links"]
    assert ["out", number.(shown.key), "requests", 1] in links

    assert ["in", number.("com.x.A#run()V"), "requests", 1] in elements[number.(shown.key)][
             "links"
           ]
  end

  test "a new element leaves the numbers of the others" do
    base = input()
    a = Enum.find(base.elements, &(&1.name == "A"))
    new = %{a | id: "new", key: "com.x.AA", name: "AA"}

    [before, later] =
      for elements <- [base.elements, [new | base.elements]] do
        files = files(%{base | elements: elements})
        {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
        for {n, [_, _, key | _]} <- Enum.zip(search["numbers"], search["entries"]), do: {key, n}
      end

    assert [{"com.x.AA", _}] = later -- before
    assert before -- later == []
  end

  test "names elements by their numbers, which the search index has" do
    files = files(input())
    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    entries = search["entries"]
    names = Enum.map(entries, &Enum.at(&1, 0))
    assert names == Enum.sort(names)

    elements =
      for {"uml/" <> name, content} <- files,
          name != "across.json",
          {_, args} = call(content),
          arg <- args,
          is_map(arg),
          {n, e} <- Map.get(arg, "elements", %{}),
          into: %{},
          do: {String.to_integer(n), e}

    entry = Map.new(Enum.zip(search["numbers"], entries))

    for {n, e} <- elements do
      [name, type, key, path, _member] = entry[n]
      assert {name, type, key} == {e["name"], e["type"], e["key"]}
      assert Enum.at(search["paths"], path) != nil

      for [dir, other, _type, _heuristic] <- e["links"] do
        assert dir in ["out", "in"]
        assert entry[other]
      end
    end

    # Every attribute is shown, also one that no output knows, but those
    # that the specification marks as internal.
    a = Enum.find(Map.values(elements), &(&1["name"] == "A"))
    assert a["attributes"] == %{"kind" => "class", "made_up" => ["shown"]}
  end

  test "names the structures that estimates call similar, by element number" do
    base = input()
    [a, b, c] = for name <- ~w(A B C), do: Enum.find(base.elements, &(&1.name == name))

    fields = fn first, second ->
      %{"fields" => [%{"first" => first, "second" => second, "value" => 90}]}
    end

    estimate = fn x, y, value ->
      [p, q] = Enum.sort([x, y], &(&1.id <= &2.id))
      attrs = fields.(p.name |> String.downcase(), q.name |> String.downcase())
      SdmapSdk.Inference.new("similar", [x.id, y.id], value, "schema_matching", "rules 1", attrs)
    end

    inferences =
      Enum.sort_by([estimate.(a, b, 83), estimate.(a, c, 91)], & &1.id)

    files = files(%{base | inferences: inferences})
    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> number_of(search, &(Enum.at(&1, 2) == e.key)) end

    elements =
      for {"uml/" <> name, content} <- files,
          name != "across.json",
          {_, args} = call(content),
          arg <- args,
          is_map(arg),
          {_n, e} <- Map.get(arg, "elements", %{}),
          into: %{},
          do: {e["name"], e}

    # The highest value first, and the asked element's field first.
    assert elements["A"]["similar"] == [
             [number.(c), 91, [["a", "c", 90]]],
             [number.(b), 83, [["a", "b", 90]]]
           ]

    assert elements["B"]["similar"] == [[number.(a), 83, [["b", "a", 90]]]]
    refute Enum.any?(files(base), fn {_path, content} -> content =~ "\"similar\"" end)
    assert files(%{base | inferences: inferences}) == files
  end

  test "rendering twice gives the same bytes" do
    assert files(input()) == files(input())
  end

  property "the files do not depend on the order of elements and links" do
    base = input()
    expected = files(base)

    check all(seed <- integer(), max_runs: 20) do
      shuffle = fn list -> Enum.sort_by(list, &:erlang.phash2({&1, seed})) end

      assert files(%{base | elements: shuffle.(base.elements), links: shuffle.(base.links)}) ==
               expected
    end
  end

  # The number of the first entry of the search index that `fun` takes.
  defp number_of(search, fun) do
    Enum.zip(search["entries"], search["numbers"])
    |> Enum.find_value(fn {entry, n} -> if fun.(entry), do: n end)
  end
end
