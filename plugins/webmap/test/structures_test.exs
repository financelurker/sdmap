# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapWebmap.StructuresTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.{DataModel, Structure}
  alias SdmapWebmap.Structures

  defp element(type, key, attributes),
    do: %Element{
      id: "id " <> key,
      type: type,
      key: key,
      name: key,
      source: "s",
      attributes: attributes
    }

  defp class(key, fields),
    do:
      element("unit", key, %{
        "kind" => "class",
        "fields" => for({n, t} <- fields, do: %{"name" => n, "type" => t})
      })

  defp method(name, parameters),
    do:
      element("function", name, %{
        "kind" => "method",
        "parameters" => parameters,
        "returns" => "void"
      })

  defp table(name, columns, references) do
    element("dataset", name, %{
      "contract" => %{"technology" => "sql", "namespace" => "db", "address" => name},
      "shape" => "table",
      "sql" => %{
        "columns" => for(c <- columns, do: %{"name" => c, "type" => "int"}),
        "references" => references
      }
    })
  end

  defp env(elements, links) do
    resolve = Structure.resolver(elements, links)

    parts =
      for %{type: t} = e when t in ["unit", "data_type", "component"] <- elements,
          into: %{},
          do: {e.id, Structure.part(e, resolve)}

    resolve = Structure.with_parts(resolve, parts)

    %{
      resolve: resolve,
      refs: Structures.refs(parts),
      data_models: %{DataModel.index(elements, links) | resolve: resolve},
      by_id: Map.new(elements, &{&1.id, &1}),
      numbers: elements |> Enum.with_index() |> Map.new(fn {e, i} -> {e.id, i} end),
      namesakes: MapSet.new(["Twin"])
    }
  end

  # The items of the files of one kind by their number.
  defp items(files, function) do
    for {_, ^function, [_file, items]} <- files, item <- items, into: %{}, do: item
  end

  defp written(keys, env) do
    diagrams = Enum.map(keys, &Structures.diagram(&1, env))
    used = keys |> Enum.zip(diagrams) |> Structures.used(env)
    map = fn list, fun -> Enum.map(list, &fun.(&1, env)) end
    numbered = for {diagram, n} <- Enum.with_index(diagrams, 1), do: {n, diagram}
    {files, _numbers} = Structures.files(numbered, used, env, map)
    files = for {path, function, args} <- files, do: {path, function, Enum.map(args, &read/1)}
    {items(files, "structures"), items(files, "classes"), files}
  end

  defp read({:json, written}), do: JSON.decode!(written)
  defp read({:list, items}), do: Enum.map(items, &read/1)
  defp read({:items, items}), do: Map.new(items, fn {n, item} -> {n, read(item)} end)
  defp read(value), do: value

  # The boxes of a diagram, as `SDMAP_STRUCTURES.found` finds them.
  defp found([_title, root], files) do
    {_, _, [refs, _most]} = List.keyfind(files, "uml/refs.js", 0)

    to = fn
      n when is_integer(n) -> refs[n]
      [_, _, _, _, lines] -> Enum.map(lines, &hd/1)
    end

    found([root], [root], to)
  end

  defp found([], boxes, _to), do: boxes

  defp found([box | queue], boxes, to) do
    new = Enum.uniq(to.(box)) -- boxes
    found(queue ++ new, boxes ++ new, to)
  end

  # The names of the boxes and the lines [from, to, member] of a diagram.
  defp drawn(boxes, classes) do
    at = boxes |> Enum.with_index() |> Map.new()
    boxes = Enum.map(boxes, &if(is_integer(&1), do: classes[&1], else: &1))

    lines =
      for {[_, _, members, _, lines], i} <- Enum.with_index(boxes),
          [to | rest] <- lines,
          at[to],
          do: {i, at[to], rest |> Enum.at(0) |> then(&(&1 && Enum.at(members, &1)))}

    {Enum.map(boxes, &Enum.at(&1, 1)), lines}
  end

  property "a diagram has the boxes and lines of its structure, and each class is written once" do
    names = for i <- 1..8, do: "C#{i}"

    check all(
            fields <- list_of(list_of(member_of(names ++ ["int"]), max_length: 3), length: 8),
            parameters <- list_of(member_of(names), min_length: 1, max_length: 3)
          ) do
      classes =
        for {name, types} <- Enum.zip(names, fields),
            do: class(name, for({t, i} <- Enum.with_index(types), do: {"f#{i}", t}))

      m = method("m", parameters)
      env = env([m | classes], [])
      keys = ["method:" <> m.id | names]
      {structures, pool, files} = written(keys, env)

      for {key, n} <- Enum.with_index(keys, 1) do
        s = Structure.of(if(key in names, do: env.resolve.({:key, key}), else: m), env.resolve)
        index = s.nodes |> Enum.with_index() |> Map.new(fn {node, i} -> {node.id, i} end)

        lines =
          for e <- s.edges do
            node = Enum.at(s.nodes, index[e.from])

            {index[e.from], index[e.to],
             node.members |> Enum.find(&(&1.name == e.role)) |> Structure.member_text()}
          end

        assert structures[n] |> found(files) |> drawn(pool) ==
                 {Enum.map(s.nodes, & &1.name), lines}
      end

      assert pool |> Map.values() |> Enum.map(&Enum.at(&1, 1)) |> Enum.sort() == names
    end
  end

  test "a bean's box has the fields of its class, and leads to their classes" do
    cart = class("Cart", [{"lines", "Line"}])
    bean = %{element("component", "Cart", %{}) | id: "id bean"}
    env = env([cart, bean, class("Line", [])], [Link.new("represents", bean.id, cart.id)])
    {structures, pool, _files} = written(["Cart"], env)

    assert ["Cart", n] = structures[1]
    assert [_, "Cart", ["~lines: Line"], 1, [[line | _]]] = pool[n]
    assert [_, "Line", [], 2, []] = pool[line]
  end

  test "a box has its whole name where other classes have its name, too" do
    twin = class("Twin", [])
    env = env([class("Use", [{"twin", "Twin"}]), twin], [])
    {_structures, pool, _files} = written(["Use"], env)

    assert [[_, "Twin", [], 1, [], "Twin"], [_, "Use", _, 0, _]] =
             pool |> Map.values() |> Enum.sort_by(&Enum.at(&1, 1))
  end

  test "a data model names its lines; a projection and a table that is not shown have their own boxes" do
    orders = table("orders", ["id", "customer_id"], ["customers"])
    customers = table("customers", ["id"], [])
    order = class("Order", [{"id", "int"}, {"note", "java.lang.String"}])
    summary = class("Summary", [])

    links = [
      Link.new("maps", order.id, orders.id, %{"fields" => [%{"field" => "id", "column" => "id"}]}),
      Link.new("derives", summary.id, order.id, %{
        "fields" => [%{"field" => "note", "path" => "note"}]
      })
    ]

    env = env([orders, customers, order, summary], links)
    keys = ["table:" <> orders.id, "table:" <> customers.id]
    {structures, pool, _files} = written(keys, env)

    assert ["orders", 0, [t1, t2, c | projections], model] = structures[1]

    assert [
             ["table", "orders", _, 0, []],
             ["table", "customers", _, 1, []],
             [_, "Order", _, 2, []]
           ] =
             Enum.map([t1, t2, c], &pool[&1])

    assert [[_, "Summary", ["/note"], 3, []]] = projections
    assert %{"sides" => [2, 0], "maps" => [[2, 0]], "chains" => [_ | _]} = model
    assert [0, 1, "association", _, _ | _] = hd(model["edges"])
    assert ["customers", 0, [^t2, ^t1 | _], _] = structures[2]

    env = %{env | numbers: Map.delete(env.numbers, customers.id)}
    {structures, _pool, _files} = written(["table:" <> orders.id], env)
    assert ["orders", 0, [_, ["table", "customers", _, nil, []] | _], _] = structures[1]
  end

  test "a diagram is in the file of its number, and no file is written without any" do
    env = env([class("C", []), method("m", ["C"])], [])
    diagram = Structures.diagram("method:id m", env)
    used = Structures.used([{"method:id m", diagram}], env)
    each = fn list, fun -> Enum.map(list, &fun.(&1, env)) end

    {files, _numbers} =
      Structures.files(for(n <- [1, 4095, 4096, 9000], do: {n, diagram}), used, env, each)

    assert for(
             {"uml/s/" <> name, "structures", [file, {:items, items}]} <- files,
             do: {name, file, Enum.map(items, &elem(&1, 0))}
           ) == [{"0.js", 0, [1, 4095]}, {"1.js", 1, [4096]}, {"2.js", 2, [9000]}]

    assert ["uml/k/0.js"] = for({"uml/k/" <> _ = path, _, _} <- files, do: path)
    assert Structures.files([], Structures.used([], env), env, fn [], _ -> [] end) == {[], %{}}
  end

  test "a new class leaves the numbers of the others" do
    methods = for c <- ~w(A C E), do: method("m#{c}", [c])
    old = for c <- ~w(A C E), do: class(c, [])
    keys = Enum.map(methods, &("method:" <> &1.id))
    {_, before, _} = keys |> written(env(old ++ methods, []))
    new = [class("B", []), method("mB", ["B"])]
    {_, later, _} = written(["method:id mB" | keys], env(new ++ old ++ methods, []))
    names = fn pool -> Map.new(pool, fn {n, [_, name | _]} -> {n, name} end) end
    assert Map.reject(names.(later), &(elem(&1, 1) == "B")) == names.(before)
  end

  test "what is written for a method does not grow with the classes it leads to" do
    count = fn n ->
      # Each class leads to all behind it.
      classes = for i <- 1..n, do: class("C#{i}", [{"next", "C#{i + 1}"}, {"far", "C#{i + 7}"}])
      methods = for i <- 1..n, do: method("m#{i}", ["C#{i}"])
      env = env(classes ++ methods, [])
      keys = Enum.map(methods, &("method:" <> &1.id))

      modules = [Structures, Structure, SdmapReach.Origins]
      calls = SdmapTest.CallCount.total(modules, fn -> written(keys, env) end)
      {_, _, files} = written(keys, env)

      {calls,
       files |> Enum.map(&Tuple.to_list/1) |> JSON.encode_to_iodata!() |> IO.iodata_length()}
    end

    [{calls, size}, {calls2, size2}] = Enum.map([200, 400], count)
    assert calls2 < 2.2 * calls
    assert size2 < 2.3 * size
  end

  # The browser tests check that the page finds the same from what is written.
  test "the golden file has the boxes of structures and where classes are used" do
    fields = %{
      "A" => ~w(B C),
      "B" => ~w(D A B),
      "C" => ~w(D E D),
      "D" => [],
      "E" => ["A"],
      "F" => ~w(G D),
      "G" => ["F"],
      "H" => []
    }

    classes = for {n, to} <- fields, do: class(n, Enum.with_index(to, &{"f#{&2}", &1}))

    message = fn name, fields ->
      %{
        element("data_type", "grpc " <> name, %{
          "grpc" => %{"kind" => "message", "fields" => fields}
        })
        | layers: ["grpc"]
      }
    end

    messages = [message.("M", [%{"name" => "n", "type" => "N", "ref" => "N"}]), message.("N", [])]
    methods = [method("m1", ~w(C int)), method("m2", ~w(G B)), method("m3", ["int"])]
    env = env(messages ++ classes ++ methods, [])
    keys = ["method:id m1", "method:id m2", "A", "F", "H"]
    {structures, pool, files} = written(keys, env)
    {_, _, [refs, max]} = List.keyfind(files, "uml/refs.js", 0)
    {_, _, [used]} = List.keyfind(files, "uml/used.js", 0)
    diagrams = for n <- 1..length(keys), do: structures[n]
    name = fn n -> pool |> Map.fetch!(n) |> Enum.at(1) end

    expected =
      for {key, n} <- Enum.with_index(keys, 1) do
        element = env.by_id[String.replace_prefix(key, "method:", "")] || env.by_id["id " <> key]
        [structures[n] | element |> Structure.of(env.resolve) |> Map.fetch!(:nodes) |> tl()]
      end

    shown_in =
      for {n, _} <- Enum.sort(pool), into: %{} do
        users =
          for u <- messages ++ methods,
              s = Structure.of(u, env.resolve),
              Enum.any?(tl(s.nodes), &(&1.name == name.(n))),
              do: u.name

        {"#{n}", users}
      end

    boxes = for [_ | nodes] <- expected, do: Enum.map(nodes, & &1.name)

    golden = %{
      "refs" => Map.new(refs, fn {n, to} -> {"#{n}", to} end),
      "max" => max,
      "used" => used,
      "names" => Map.new(pool, fn {n, [_, name | _]} -> {"#{n}", name} end),
      "diagrams" => diagrams,
      "boxes" => boxes,
      "shown_in" => shown_in
    }

    path = Path.join(__DIR__, "browser/golden/found.json")
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(path, json(golden))
    assert path |> File.read!() |> JSON.decode!() == golden |> JSON.encode!() |> JSON.decode!()
  end

  defp json(map) do
    lines =
      for {k, v} <- Enum.sort(map),
          do: "  #{JSON.encode!(k)}: #{SdmapSpec.CanonicalJson.encode!(v)}"

    "{\n" <> Enum.join(lines, ",\n") <> "\n}\n"
  end
end
