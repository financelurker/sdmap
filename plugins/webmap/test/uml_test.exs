# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.UmlTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmSdk.{Element, Link}

  defp input do
    artifact = Element.new("artifact", "s", "artifact", name: "app 1.0")
    pkg = Element.new("package", "s", "com.x", parent: artifact.id, layers: ["java"])

    classes =
      for name <- ["A", "B", "C"] do
        Element.new("class", "s", "com.x." <> name,
          name: name,
          parent: pkg.id,
          layers: ["java"],
          attributes: %{"kind" => "class", "strings" => ["hidden"]}
        )
      end

    [a, b, c] = classes

    run =
      Element.new("method", "s", "com.x.A#run()V",
        name: "run()",
        parent: a.id,
        layers: ["java"]
      )

    lib =
      Element.new("library", "s", "pkg:maven/g/a@1", parent: artifact.id, layers: ["libraries"])

    %SdmSdk.Output.Input{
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

  defp files(input) do
    input
    |> SdmWebmap.Uml.files(SdmWebmap.Data.shown_attributes())
    |> Enum.map(fn {path, content} -> {path, IO.iodata_to_binary(content)} end)
  end

  # Each file calls one function of SDM_UML with JSON arguments.
  defp call(content) do
    [_, function, args] = Regex.run(~r/\ASDM_UML\.(\w+)\((.*)\);\n\z/s, content)
    {function, JSON.decode!("[" <> args <> "]")}
  end

  test "writes the start file, the search index and one file per inner diagram" do
    files = files(input())
    paths = Enum.map(files, &elem(&1, 0))
    assert ["uml/map.js", "uml/search.js" | chunks] = paths
    assert chunks == Enum.sort(chunks)
    assert Enum.all?(chunks, &(&1 =~ ~r"\Auml/d/[0-9a-f]{20}\.js\z"))

    {"map", [map]} = files |> List.keyfind("uml/map.js", 0) |> elem(1) |> call()
    assert map["name"] == "Demo"
    assert map["views"] == [%{"name" => "code", "base" => "uml/"}]
    assert map["view"] == "code"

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

  test "writes each view on its own and links beans and classes across views" do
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

    all = ["java", "libraries", "spring"]

    input = %{
      base
      | elements: Enum.sort_by([bean | base.elements], & &1.id),
        links:
          Enum.sort_by([Link.new("represents", bean.id, a.id) | base.links], &Link.sort_key/1),
        views: [
          %{name: "code", layers: all, abstractions: []},
          %{name: "spring", layers: all, abstractions: ["spring"]}
        ]
    }

    files = files(input)
    paths = Enum.map(files, &elem(&1, 0))
    assert "uml/map.js" in paths
    assert "uml/v/spring/map.js" in paths
    assert "uml/v/spring/search.js" in paths
    assert Enum.any?(paths, &String.starts_with?(&1, "uml/v/spring/d/"))

    {"map", [code]} = files |> List.keyfind("uml/map.js", 0) |> elem(1) |> call()
    {"map", [spring]} = files |> List.keyfind("uml/v/spring/map.js", 0) |> elem(1) |> call()

    views = [
      %{"name" => "code", "base" => "uml/"},
      %{"name" => "spring", "base" => "uml/v/spring/"}
    ]

    assert code["views"] == views and spring["views"] == views
    assert spring["view"] == "spring"

    details = fn prefix ->
      for {path, content} <- files,
          String.starts_with?(path, prefix <> "d/") or path == prefix <> "map.js",
          {_, args} = call(content),
          d = List.last(args),
          {_, e} <- d["elements"],
          do: e
    end

    spring_bean = Enum.find(details.("uml/v/spring/"), &(&1["type"] == "component"))
    assert spring_bean["elsewhere"] == [["code", "class", "com.x.A", "A"]]

    code_class = Enum.find(details.("uml/"), &(&1["key"] == "com.x.A" and &1["type"] == "class"))
    assert code_class["elsewhere"] == [["spring", "component", "com.x.A", "A"]]

    # The class is shown in the view spring only on the lower level of its
    # bean, which has a diagram file of its own.
    level_file = "uml/v/spring/d/#{level_hash(bean.id, "java")}.js"
    {"diagram", [_, level]} = files |> List.keyfind(level_file, 0) |> elem(1) |> call()
    assert Enum.any?(Map.values(level["elements"]), &(&1["key"] == "com.x.A"))

    # Its bean names the level: «service», its name and the names of its
    # levels stay at the top.
    [levels] =
      for {path, content} <- files,
          String.starts_with?(path, "uml/v/spring/d/"),
          {"diagram", [_, d]} = call(content),
          b <- d["boxes"],
          b["levels"] != nil,
          do: b["levels"]

    assert [%{"name" => "java", "h" => h, "head" => 3}] = levels

    # The map lists the levels by kind of box, and the search says where
    # an element on a level lies.
    assert spring["levels"] == %{"spring" => ["spring", "java"]}
    assert code["levels"] == %{}

    {"search", [search]} =
      files |> List.keyfind("uml/v/spring/search.js", 0) |> elem(1) |> call()

    [class_entry] = for [_, "class", "com.x.A", path, _] <- search["entries"], do: path
    assert search["where"][Integer.to_string(class_entry)] == "A (java)"
    assert h == level_hash(bean.id, "java")
  end

  defp level_hash(box_id, level),
    do: binary_part(SdmSpec.Id.digest(box_id <> "#level:" <> level), 0, 20)

  test "links the top of a chain of representers to the class at its bottom" do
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

    all = ["grpc", "java", "libraries", "spring"]

    input = %{
      base
      | elements: Enum.sort_by([bean, service | base.elements], & &1.id),
        links:
          Enum.sort_by(
            [
              Link.new("represents", bean.id, a.id),
              Link.new("represents", service.id, bean.id) | base.links
            ],
            &Link.sort_key/1
          ),
        views: [
          %{name: "augmented", layers: all, abstractions: ["grpc", "spring"]},
          %{name: "code", layers: all, abstractions: []}
        ]
    }

    files = files(input)

    details = fn prefix ->
      for {path, content} <- files,
          String.starts_with?(path, prefix <> "d/") or path == prefix <> "map.js",
          {_, args} = call(content),
          d = List.last(args),
          {_, e} <- d["elements"],
          do: e
    end

    augmented = details.("uml/")
    top = Enum.find(augmented, &(&1["key"] == "grpc:A"))
    assert top["elsewhere"] == [["code", "class", "com.x.A", "A"]]

    # The bean and the class are on the levels of the service.
    for {level, key} <- [{"spring", "com.x.A"}, {"java", "com.x.A"}] do
      file = "uml/d/#{level_hash(service.id, level)}.js"
      {"diagram", [_, d]} = files |> List.keyfind(file, 0) |> elem(1) |> call()
      assert Enum.any?(Map.values(d["elements"]), &(&1["key"] == key))
    end

    class = Enum.find(details.("uml/v/code/"), &(&1["key"] == "com.x.A"))
    assert class["elsewhere"] == [["augmented", "component", "grpc:A", "AService"]]
  end

  test "writes the interfaces of a component as ports of its root box" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))

    endpoint =
      Element.new("operation", "s", "http - GET /x",
        name: "GET /x",
        parent: artifact.id,
        layers: ["spring"]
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
      Element.new("method", "s", key,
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
      for {"uml/" <> _, content} <- files,
          {f, [_ | _] = args} = call(content),
          f in ["map", "diagram"],
          reduce: %{} do
        acc -> Map.merge(acc, List.last(args)["elements"] || %{})
      end

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> Enum.find_index(search["entries"], &(Enum.at(&1, 2) == e.key)) end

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

  test "a run of calls that prepare a message is one prepare step" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    b = Enum.find(base.elements, &(&1.key == "com.x.B"))
    run = Enum.find(base.elements, &(&1.key == "com.x.A#run()V"))

    method = fn class, key, name ->
      Element.new("method", "s", key, name: name, parent: class.id, layers: ["java"])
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
        attributes: %{"java" => %{"class" => "com.x.B"}}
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
      for {"uml/" <> _, content} <- files,
          {f, [_ | _] = args} = call(content),
          f in ["map", "diagram"],
          reduce: %{} do
        acc -> Map.merge(acc, List.last(args)["elements"] || %{})
      end

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> Enum.find_index(search["entries"], &(Enum.at(&1, 2) == e.key)) end

    assert elements["#{number.(run)}"]["calls"] == [
             ["prepare", "Prepare Hello"],
             [number.(y), number.(b)]
           ]
  end

  test "a dispatched call of an extension point lists the methods it may reach" do
    base = input()
    b = Enum.find(base.elements, &(&1.key == "com.x.B"))
    c = Enum.find(base.elements, &(&1.key == "com.x.C"))
    run = Enum.find(base.elements, &(&1.key == "com.x.A#run()V"))

    method = fn class, name, access ->
      Element.new("method", "s", class.key <> "#" <> name <> "()V",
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
      for {"uml/" <> _, content} <- files,
          {f, [_ | _] = args} = call(content),
          f in ["map", "diagram"],
          reduce: %{} do
        acc -> Map.merge(acc, List.last(args)["elements"] || %{})
      end

    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> Enum.find_index(search["entries"], &(Enum.at(&1, 2) == e.key)) end

    assert elements["#{number.(run)}"]["calls"] == [
             ["alt", "B.go()", [[number.(c_go), number.(c)]]],
             ["alt", "B.stop()", []],
             [number.(plain), number.(c)]
           ]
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
      Element.new("method", "s", key,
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
      Enum.find_index(search["entries"], &(Enum.at(&1, 2) == e.key and Enum.at(&1, 1) == e.type))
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
    # bean in place of the endpoint, with its fields and a port on serve();
    # A uses nothing on the right.
    assert [_x, _y, _w, _h, "Triggers", [contract]] = box_a["regions"]["left"]

    assert [_, _, _, _, rn, "Req", nil, "message", "control", 1, 0, [0], 0, ["id: string"]] =
             contract

    assert rn == number.(request)
    assert box_a["regions"]["right"] == nil
    assert [_, _] = box_a["frame"]

    assert [[_, _, _, _, _, _, _, [["in", 0, _y]]], [_, _, _, _, _, _, _, []]] =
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
    # holds its structure.
    assert activities["#{number.(serve)}"]["messages"] == [
             ["Req", nil, "message", "in", 0, "grpc x.Req", number.(request)]
           ]

    assert %{"grpc x.Req" => req} = structures
    assert req["title"] == "Req"
    request_n = number.(request)

    assert [[0, 0, _w, _h, "message", "Req", ["id: string"], 1, [], ^request_n, []]] =
             req["boxes"]

    assert req["edges"] == [] and req["more"] == 0

    assert Map.keys(activities) == Enum.sort(["#{number.(serve)}", "#{number.(work)}"])

    # A method with a structure is named by its signature and points to
    # the file of its structure, a class diagram with the method on top.
    assert %{"label" => "x(a: A)", "structure" => sh} = elements["#{number.(x)}"]
    assert for({"uml/s/" <> f, _} <- files, do: f) == ["#{sh}.js"]

    assert {"structure", [^sh, xs]} =
             files |> List.keyfind("uml/s/#{sh}.js", 0) |> elem(1) |> call()

    assert xs["title"] == "x"

    # A is shown as its bean in this view, so the box names the bean.
    a_n = number.(bean_a)

    assert [
             [_, _, _, _, "parameters", "x", ["a: A"], 1, [0], _, [[0, ^a_n]]],
             [_, _, _, _, _, "A", _, 0, [], ^a_n, []]
           ] = xs["boxes"]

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

    assert req_flow["consumed"] == [
             ["exposes", [number.(endpoint), "GET /x"], [[number.(serve), "serve()"]]]
           ]

    refute req_flow["truncated"]
    assert flow.(endpoint)["consumed"] == req_flow["consumed"]
    assert flow.(bean_a)["used_in"] == [[number.(x), "x(a: A)"]]

    assert [["association", _, ["a 1", _, _]]] = xs["edges"]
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
             ["object", nil, "f : int", nil, [], [], "in"],
             ["final", nil, nil, nil, [], [], nil]
           ]

    assert w["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil], [3, 4, nil]]
    assert w["params"] == []
    assert w["result"] == nil
  end

  test "marks the ports of a behaviour whose many contracts share one, on a bus" do
    base = input()
    artifact = Enum.find(base.elements, &(&1.type == "artifact"))
    a = Enum.find(base.elements, &(&1.key == "com.x.A"))

    on =
      Element.new("method", "s", "com.x.A#on()V",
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
                "contract" => SdmSpec.Contract.attribute("message", "kafka", nil, "t#{i}")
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
        Enum.map(topics, &Link.new("listens", on.id, &1.id))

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
    assert Enum.all?(ports, &match?(["in", _, _, 1], &1))
    assert ports |> Enum.map(&Enum.at(&1, 2)) |> Enum.uniq() |> length() == 1
  end

  test "numbers elements by their place in the search index" do
    files = files(input())
    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    entries = search["entries"]
    names = Enum.map(entries, &Enum.at(&1, 0))
    assert names == Enum.sort(names)

    elements =
      for {"uml/" <> _, content} <- files,
          {_, args} = call(content),
          arg <- args,
          is_map(arg),
          {n, e} <- Map.get(arg, "elements", %{}),
          into: %{},
          do: {String.to_integer(n), e}

    for {n, e} <- elements do
      [name, type, key, path, _member] = Enum.at(entries, n)
      assert {name, type, key} == {e["name"], e["type"], e["key"]}
      assert Enum.at(search["paths"], path) != nil

      for [dir, other, _type, _heuristic] <- e["links"] do
        assert dir in ["out", "in"]
        assert other in 0..(length(entries) - 1)
      end
    end

    # Attributes not meant for display stay out.
    a = Enum.find(Map.values(elements), &(&1["name"] == "A"))
    assert a["attributes"] == %{"kind" => "class"}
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
      SdmSdk.Inference.new("similar", [x.id, y.id], value, "schema_matching", "rules 1", attrs)
    end

    inferences =
      Enum.sort_by([estimate.(a, b, 83), estimate.(a, c, 91)], & &1.id)

    files = files(%{base | inferences: inferences})
    {"search", [search]} = files |> List.keyfind("uml/search.js", 0) |> elem(1) |> call()
    number = fn e -> Enum.find_index(search["entries"], &(Enum.at(&1, 2) == e.key)) end

    elements =
      for {"uml/" <> _, content} <- files,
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

  test "gives a structure with estimates the levels similar and family" do
    base = input()
    [a, b, c] = for name <- ~w(A B C), do: Enum.find(base.elements, &(&1.name == name))

    with_fields = fn e, fields ->
      put_in(e.attributes["fields"], for(f <- fields, do: %{"name" => f, "type" => "long"}))
    end

    a = with_fields.(a, ~w(id total))
    b = with_fields.(b, ~w(orderId total))
    elements = Enum.map(base.elements, &(%{a.id => a, b.id => b}[&1.id] || &1))
    [first, _] = Enum.sort([a.id, b.id])
    pairs = [{"id", "orderId"}, {"total", "total"}]
    pairs = if first == a.id, do: pairs, else: Enum.map(pairs, fn {x, y} -> {y, x} end)

    similar =
      SdmSdk.Inference.new("similar", [a.id, b.id], 83, "schema_matching", "rules 1", %{
        "fields" => for({x, y} <- pairs, do: %{"first" => x, "second" => y, "value" => 90})
      })

    family =
      SdmSdk.Inference.new("family", [a.id, b.id, c.id], 61, "schema_matching", "rules 1", %{
        "meanings" => [
          %{
            "name" => "id",
            "fields" =>
              Enum.sort_by(
                [
                  %{"element" => a.id, "field" => "id"},
                  %{"element" => b.id, "field" => "orderId"}
                ],
                & &1["element"]
              )
          }
        ]
      })

    input = %{base | elements: elements, inferences: Enum.sort_by([similar, family], & &1.id)}
    files = files(input)
    {"map", [map]} = files |> List.keyfind("uml/map.js", 0) |> elem(1) |> call()
    assert map["levels"]["fields"] |> Enum.sort() == Enum.sort(["fields", "similar ≈", "family"])

    texts =
      for {_path, content} <- files, String.contains?(content, "compare all"), do: content

    assert [_, _] = texts
    compare = Enum.find(texts, &(&1 =~ "B ~ 0.83"))
    assert compare =~ "A           │ B ~ 0.83"
    assert compare =~ "id: long"
    assert compare =~ "orderId: long ~ 0.90"
    assert Enum.any?(files, fn {_p, content} -> content =~ "family ~ 0.61" end)

    # The cards beside a selected box: fields, partners and the family with
    # its findings, here the meaning id that C lacks.
    assert [card] = for({_p, content} <- files, content =~ "\"cards\"", do: content)
    assert card =~ ~s(["fields",[["2 fields",""]]])
    assert card =~ ~s(["B ~ 0.83","estimate"])

    assert card =~
             ~s(["family ~ 0.61",[["3 structures · 1 technology",""],["1 finding","finding"])

    assert card =~ ~s(["no id in C","finding"])

    # Without estimates, no box gets levels.
    refute files(base) |> List.keyfind("uml/map.js", 0) |> elem(1) |> Kernel.=~("similar ≈")
    assert files(input) == files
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
end
