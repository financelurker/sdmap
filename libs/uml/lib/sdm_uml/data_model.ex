# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.DataModel do
  @moduledoc """
  The data model of a table (a `dataset` of technology `sql`) as one
  diagram with two sides, as the web map shows it when zooming into the
  table:

    * **Database** (left): the table and the tables it reaches through
      foreign keys (`sql.references`, both ways), as classes with the
      stereotype `table`: their columns as attributes (`{PK}`, `{FK}`),
      and an association from the table with the foreign key to the table
      it refers to, named by the column where the map knows it (from the
      `maps` link of the entity that owns it).
    * **Application** (right): the class diagram (`SdmUml.Structure`) of
      the entity that `maps` to the table, with the entities, embeddables
      and other classes it reaches, and the projections that are derived
      from them (`derives` links): each a box with the stereotype
      `projection` and its derived properties (`/number: String`).

  Between the sides, a `maps` edge leads from each entity to its table,
  each in a lane of its own in the corridor between the sides. A
  projection's edge to its entity has the kind `derive` and points to
  the entity.

  Each side is laid out by `SdmUml.Structure.Layout`; the right side is
  placed right of the left one. The result is a pure function of the
  elements and links.
  """

  alias SdmSdk.Element
  alias SdmUml.{Build, Structure}
  alias SdmUml.Structure.Layout
  alias SdmUml.Structure.Node

  @f 20
  @corridor 9 * @f
  @lane 14
  @max_tables 30

  @typedoc "What `of/2` needs of the map, built once by `index/2`."
  @type index :: %{
          by_id: %{String.t() => Element.t()},
          tables: %{String.t() => String.t()},
          maps_to: %{String.t() => String.t()},
          mapped_by: %{String.t() => [String.t()]},
          map_fields: %{String.t() => [map()]},
          derived: %{String.t() => [{String.t(), [map()]}]},
          resolve: Structure.resolver()
        }

  @typedoc "The boxes of both sides and their layout."
  @type t :: %{nodes: [Node.t()], edges: [map()], layout: Layout.t()}

  @doc "Indexes the elements and links of a map for `of/2`."
  @spec index([Element.t()], [SdmSdk.Link.t()]) :: index()
  def index(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})

    tables =
      for e <- elements,
          sql?(e),
          into: %{},
          do: {table_key(e, e.attributes["contract"]["address"]), e.id}

    maps = links |> Enum.filter(&(&1.type == "maps")) |> Enum.sort_by(&{&1.from, &1.to})

    derives =
      links
      |> Enum.filter(&(&1.type == "derives" and by_id[&1.from] != nil))
      |> Enum.sort_by(&{&1.to, &1.from})

    %{
      by_id: by_id,
      tables: tables,
      maps_to: Map.new(maps, &{&1.from, &1.to}),
      mapped_by: maps |> Enum.group_by(& &1.to, & &1.from),
      map_fields: Map.new(maps, &{&1.from, List.wrap(&1.attributes["fields"])}),
      derived: Enum.group_by(derives, & &1.to, &{&1.from, List.wrap(&1.attributes["fields"])}),
      resolve: Structure.resolver(elements, links)
    }
  end

  @doc "The data model of a table, or `nil` for any other element."
  @spec of(String.t(), index()) :: t() | nil
  def of(id, index) do
    case index.by_id[id] do
      %Element{} = table -> if sql?(table), do: build(table, index)
      _ -> nil
    end
  end

  defp sql?(%Element{type: "dataset", attributes: %{"contract" => %{"technology" => "sql"}}}),
    do: true

  defp sql?(_), do: false

  defp table_key(e, address), do: {e.attributes["contract"]["namespace"], address}

  ## Building

  defp build(table, index) do
    left = database(table, index)
    right = application(table, index)
    compose(left, right, index)
  end

  # The tables, breadth first through foreign keys both ways.
  defp database(root, index) do
    {order, links} = reach([root.id], MapSet.new([root.id]), [root.id], [], index)
    fks = Map.new(order, &{&1, fk_columns(&1, index)})

    nodes =
      for id <- order do
        t = index.by_id[id]
        sql = t.attributes["sql"] || %{}
        pk = MapSet.new(sql["primary_key"] || [])
        fk = fks[id] |> Map.values() |> List.flatten() |> MapSet.new()

        %Node{
          id: id,
          name: t.name,
          element: id,
          stereotype: "table",
          members:
            for(c <- List.wrap(sql["columns"]), is_binary(c["name"]), do: column(c, pk, fk))
        }
      end

    # Edges point the way the walk found them (for the layout); `fk`
    # says which end holds the foreign key.
    edges =
      for {parent, child, holder} <- links do
        target = if holder == parent, do: child, else: parent
        role = fks[holder] |> Map.get(target, []) |> List.first()

        %{
          from: parent,
          to: child,
          kind: :association,
          role: role || "",
          multiplicity: nil,
          reverse: holder != parent
        }
      end

    {%Structure{root: root.id, nodes: nodes, edges: Enum.map(edges, &Map.delete(&1, :reverse))},
     edges}
  end

  # A column as an attribute: its type, marked `{PK}` and `{FK}`.
  defp column(c, pk, fk) do
    marks =
      [
        if(MapSet.member?(pk, c["name"]), do: "PK"),
        if(MapSet.member?(fk, c["name"]), do: "FK")
      ]
      |> Enum.reject(&is_nil/1)

    type = c["type"] && Build.simple_type(to_string(c["type"]))
    type = if marks == [], do: type, else: "#{type} {#{Enum.join(marks, ", ")}}"
    %{name: c["name"], type: type, visibility: nil, result: false}
  end

  defp reach([], _seen, order, links, _index), do: {Enum.reverse(order), Enum.reverse(links)}

  defp reach([id | queue], seen, order, links, index) do
    found =
      (Enum.map(out_refs(id, index), &{&1, id}) ++ Enum.map(in_refs(id, index), &{&1, &1}))
      |> Enum.reject(fn {other, _} -> other == id end)
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.sort()

    {queue, seen, order, links} =
      Enum.reduce(found, {queue, seen, order, links}, fn {other, holder}, {q, s, o, l} ->
        if MapSet.member?(s, other) or length(o) >= @max_tables,
          do: {q, s, o, l},
          else: {q ++ [other], MapSet.put(s, other), [other | o], [{id, other, holder} | l]}
      end)

    reach(queue, seen, order, links, index)
  end

  defp out_refs(id, index) do
    t = index.by_id[id]
    ns = t.attributes["contract"]["namespace"]

    for name <- List.wrap((t.attributes["sql"] || %{})["references"]),
        is_binary(name),
        ref = index.tables[{ns, name}] || only_named(index, ns, name),
        ref != nil,
        uniq: true,
        do: ref
  end

  defp only_named(index, ns, name) do
    case for({{^ns, a}, id} <- index.tables, String.ends_with?(a, "." <> name), do: id) do
      [only] -> only
      _ -> nil
    end
  end

  defp in_refs(id, index) do
    for {_, other} <- index.tables, other != id, id in out_refs(other, index), do: other
  end

  # The foreign key columns of a table by the table they refer to, from
  # the maps links of its entities: a field whose type is an entity that
  # maps to another table.
  defp fk_columns(table_id, index) do
    for class_id <- Map.get(index.mapped_by, table_id, []),
        class = index.by_id[class_id],
        class != nil,
        types = Map.new(class.attributes["fields"] || [], &{&1["name"], &1["type"]}),
        %{"field" => field, "column" => column} <- index.map_fields[class_id] || [],
        target_class = index.resolve.({:key, types[field] || ""}),
        target_class != nil,
        target = index.maps_to[target_class.id],
        target != nil and target != table_id,
        reduce: %{} do
      acc -> Map.update(acc, target, [column], &Enum.uniq(&1 ++ [column]))
    end
  end

  # The entity that maps the table, its class diagram, and the
  # projections derived from its classes.
  defp application(table, index) do
    case index.mapped_by
         |> Map.get(table.id, [])
         |> Enum.map(&index.by_id[&1])
         |> Enum.reject(&is_nil/1)
         |> Enum.sort_by(& &1.key) do
      [] ->
        nil

      [entity | _] ->
        s = Structure.of(entity, index.resolve)
        ids = MapSet.new(s.nodes, & &1.id)

        projections =
          for n <- s.nodes,
              {pid, fields} <- Map.get(index.derived, n.id, []),
              not MapSet.member?(ids, pid),
              p = index.by_id[pid],
              uniq: true do
            {n.id, projection_node(p, fields, n, index)}
          end
          |> Enum.uniq_by(fn {_, node} -> node.id end)

        %Structure{
          s
          | nodes: s.nodes ++ Enum.map(projections, &elem(&1, 1)),
            edges:
              s.edges ++
                for {from, node} <- projections do
                  %{
                    from: from,
                    to: node.id,
                    kind: :association,
                    role: "«derive»",
                    multiplicity: nil
                  }
                end
        }
    end
  end

  defp projection_node(p, fields, _entity_node, index) do
    %Node{
      id: p.id,
      name: Build.simple_type(p.key),
      element: p.id,
      stereotype: "projection",
      members:
        for %{"field" => f} <- Enum.uniq_by(fields, & &1["field"]) do
          %{name: "/" <> f, type: property_type(p, f, index), visibility: nil, result: false}
        end
    }
  end

  # The type of a derived property: its getter's or record accessor's
  # result, else the type of the class's field of that name.
  defp property_type(p, field, index) do
    cap = String.upcase(String.first(field)) <> String.slice(field, 1..-1//1)
    accessors = for name <- ["get" <> cap, "is" <> cap, field], do: "#" <> name <> "()"

    returned =
      index.by_id
      |> Map.values()
      |> Enum.filter(&(&1.type == "method" and &1.parent == p.id))
      |> Enum.sort_by(& &1.key)
      |> Enum.find_value(&accessor_type(&1, accessors))

    declared =
      Enum.find_value(p.attributes["fields"] || [], &(&1["name"] == field and &1["type"]))

    case returned || declared do
      nil -> nil
      type -> Build.simple_type(type)
    end
  end

  defp accessor_type(%Element{key: key, attributes: a}, accessors) do
    if Enum.any?(accessors, &String.contains?(key, &1)), do: a["generic_returns"] || a["returns"]
  end

  ## Composition

  defp compose({left_s, left_edges}, right_s, index) do
    l = Layout.layout(left_s)
    l = %{l | edges: flip(l.edges, left_edges)}

    case right_s do
      nil ->
        %{nodes: left_s.nodes, edges: left_s.edges, layout: l}

      right_s ->
        r = Layout.layout(right_s)
        dx = l.width + @corridor
        r_boxes = Enum.map(r.boxes, &%{&1 | x: &1.x + dx})

        r_edges = Enum.map(r.edges, &shift_edge(&1, dx))

        maps = maps_edges(l, r_boxes, r, dx, index)

        layout = %{
          width: dx + r.width,
          height: max(l.height + 2 * @f + 8 * length(maps), r.height),
          boxes: l.boxes ++ Enum.map(r_boxes, &%{&1 | root: false}),
          edges: l.edges ++ r_edges ++ maps
        }

        %{
          nodes: left_s.nodes ++ right_s.nodes,
          edges: left_s.edges ++ right_s.edges,
          layout: layout
        }
    end
  end

  # An edge of the right side, moved right; an edge to a projection
  # becomes a «derive» that points to the class it is derived from.
  defp shift_edge(e, dx) do
    e = %{e | points: Enum.map(e.points, fn {x, y} -> {x + dx, y} end)}
    e = if e.label, do: %{e | label: %{e.label | x: e.label.x + dx}}, else: e

    if e.label && e.label.text =~ "«derive»",
      do: %{
        e
        | kind: :derive,
          points: Enum.reverse(e.points),
          label: %{e.label | text: "«derive»"}
      },
      else: e
  end

  # Edges whose foreign key is at the child point from it to the parent.
  defp flip(edges, walk_edges) do
    reverse = for(e <- walk_edges, e.reverse, into: MapSet.new(), do: {e.from, e.to})

    Enum.map(edges, fn e ->
      e = if e.label, do: %{e | label: %{e.label | text: String.trim(e.label.text)}}, else: e
      e = if e.label && e.label.text == "", do: %{e | label: nil}, else: e

      if MapSet.member?(reverse, {e.from, e.to}),
        do: %{e | points: Enum.reverse(e.points)},
        else: e
    end)
  end

  # From each entity of the right side to its table on the left: up into
  # the gap above the box, left into the corridor, along its own lane,
  # and into the table's right side at its head.
  defp maps_edges(l, r_boxes, _r, dx, index) do
    tables = Map.new(l.boxes, &{&1.id, &1})
    head = Layout.head()
    below = l.height + @f

    r_boxes
    |> Enum.filter(&(index.maps_to[&1.id] && tables[index.maps_to[&1.id]]))
    |> Enum.sort_by(&{&1.y, &1.x})
    |> Enum.with_index()
    |> Enum.map(fn {b, i} ->
      t = tables[index.maps_to[b.id]]
      lane = dx - @corridor + div(@corridor, 3) + i * @lane
      ty = t.y + div(head, 2) + i * 4
      leftmost? = not Enum.any?(r_boxes, &(&1.x < b.x and &1.y < b.y + b.h and &1.y + &1.h > b.y))

      # Into the table's right side, or from below where another table
      # stands between it and the corridor.
      blocked? =
        Enum.any?(l.boxes, &(&1.x > t.x and &1.y < ty and &1.y + &1.h > ty))

      ending =
        if blocked?,
          do: [
            {lane, below + i * 8},
            {t.x + t.w - 2 * @f, below + i * 8},
            {t.x + t.w - 2 * @f, t.y + t.h}
          ],
          else: [{lane, ty}, {t.x + t.w, ty}]

      start =
        if leftmost? do
          by = b.y + div(head, 2)
          [{b.x, by}, {lane, by}]
        else
          gy = b.y - 30 - i * 4
          [{b.x + 2 * @f, b.y}, {b.x + 2 * @f, gy}, {lane, gy}]
        end

      points = start ++ ending
      {lx, ly} = List.last(ending)

      %{
        from: b.id,
        to: t.id,
        kind: :maps,
        points: points,
        label: %{text: "maps", x: lx + 6, y: ly - 6}
      }
    end)
  end
end
