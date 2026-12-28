# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.StructuresTest do
  use ExUnit.Case, async: true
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
    parts = for %{type: "unit"} = e <- elements, into: %{}, do: {e.id, Structure.part(e, resolve)}
    resolve = Structure.with_parts(resolve, parts)

    %{
      resolve: resolve,
      data_models: %{DataModel.index(elements, links) | resolve: resolve},
      by_id: Map.new(elements, &{&1.id, &1}),
      numbers: elements |> Enum.with_index() |> Map.new(fn {e, i} -> {e.id, i} end)
    }
  end

  # The items of the files of one kind by their number.
  defp items(files, function) do
    for {_, ^function, [n, items]} <- files,
        {item, i} <- Enum.with_index(items),
        item != 0,
        into: %{} do
      {n * 256 + i, item}
    end
  end

  defp written(keys, env) do
    diagrams = Enum.map(keys, &Structures.diagram(&1, env))
    files = Structures.files(diagrams, env, fn list, fun -> Enum.map(list, &fun.(&1, env)) end)
    {items(files, "structures"), items(files, "classes"), files}
  end

  # The names of the boxes and the lines [from, to, member] of a diagram.
  defp drawn([_title, _more, boxes], classes) do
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
      {structures, pool, _files} = written(keys, env)

      for {key, n} <- Enum.with_index(keys, 1) do
        s = Structure.of(if(key in names, do: env.resolve.({:key, key}), else: m), env.resolve)
        index = s.nodes |> Enum.with_index() |> Map.new(fn {node, i} -> {node.id, i} end)

        lines =
          for e <- s.edges do
            node = Enum.at(s.nodes, index[e.from])

            {index[e.from], index[e.to],
             node.members |> Enum.find(&(&1.name == e.role)) |> Structure.member_text()}
          end

        assert drawn(structures[n], pool) == {Enum.map(s.nodes, & &1.name), lines}
      end

      assert pool |> Map.values() |> Enum.map(&Enum.at(&1, 1)) |> Enum.sort() == names
    end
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

  test "256 diagrams share a file, and no file is written without any" do
    methods = for i <- 1..300, do: method("m#{i}", ["C"])
    env = env([class("C", []) | methods], [])
    {structures, pool, files} = written(Enum.map(methods, &("method:" <> &1.id)), env)

    assert Enum.map(files, &elem(&1, 0)) == ["uml/k/0.js", "uml/s/0.js", "uml/s/1.js"]
    assert map_size(pool) == 1
    assert for(i <- 1..300, do: hd(structures[i])) == Enum.map(methods, & &1.name)
    assert Structures.files([], env, fn [], _ -> [] end) == []
  end
end
