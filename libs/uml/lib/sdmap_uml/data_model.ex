# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.DataModel do
  @moduledoc """
  The data model of a table (a `dataset` of technology `sql`), or of a kind
  of nodes or relationships in a graph database, as one
  diagram with two sides, as the web map shows it when zooming into the
  table:

    * **Database** (left): the table and the tables it reaches through
      foreign keys (`sql.references`, both ways), as classes with the
      stereotype `table`: their columns as attributes (`{PK}`, `{FK}`),
      and an association from the table with the foreign key to the table
      it refers to, named by the column where the map knows it (from the
      `maps` link of the entity that owns it).
      For the nodes or relationships of a graph database (a `dataset` with
      the attribute `graph`), the kinds of nodes and relationships it is
      connected to, as classes with the stereotypes `node` and
      `relationship`: their properties as attributes (`{ID}`), a line from
      the nodes that a relationship starts at, and an arrow to those it
      leads to.
    * **Application** (right): the class diagram (`SdmapUml.Structure`) of
      the entity that `maps` to the table, with the entities, embeddables
      and other classes it reaches, and the projections that are derived
      from them (`derives` links): each a box with the stereotype
      `projection` and its derived properties (`/number: String`).

  Between the sides, a `maps` edge leads from the head of each entity to
  the right side of its table, routed around the boxes of both sides
  (`SdmapUml.Structure.Route`, with the lines already drawn as lines to
  cross only at a cost), straight where the two face each other. A
  projection's edge to its entity has the kind `derive` and points to
  the entity.

  Its `chains` join the members that stand for the same data: a column
  and the field that maps to it, and the properties derived from that
  field (a computed property is in the chain of each field it reads), for
  the page to highlight together.

  Each side is laid out by `SdmapUml.Structure.Layout`, upright rather than
  wide; the right side is placed right of the left one. The result is a pure function of the
  elements and links.
  """

  alias SdmapSdk.Element
  alias SdmapSpec.Contract
  alias SdmapUml.{Build, Structure}
  alias SdmapUml.Structure.Layout
  alias SdmapUml.Structure.Node
  alias SdmapUml.Structure.Route

  @f 20
  @corridor 9 * @f
  @max_tables 30
  @start "«start»"

  @typedoc "How nodes and a relationship meet: it starts at them (`:from`) or leads to them (`:to`)."
  @type half :: :from | :to

  @typedoc "What `of/2` needs of the map, built once by `index/2`."
  @type index :: %{
          by_id: %{String.t() => Element.t()},
          tables: %{{String.t() | nil, String.t()} => String.t()},
          suffixes: %{{String.t() | nil, String.t()} => [String.t()]},
          referred_by: %{String.t() => [String.t()]},
          halves: %{String.t() => [{String.t(), half()}]},
          maps_to: %{String.t() => String.t()},
          maps_all: %{String.t() => [String.t()]},
          mapped_by: %{String.t() => [String.t()]},
          map_fields: %{String.t() => [map()]},
          map_links: %{String.t() => [{String.t(), [map()]}]},
          derived: %{String.t() => [{String.t(), [map()]}]},
          resolve: Structure.resolver()
        }

  @typedoc """
  The boxes of both sides, their layout, and the chains of members that
  stand for the same data: each a list of `{node id, member index}`.
  """
  @type t :: %{
          nodes: [Node.t()],
          edges: [map()],
          layout: Layout.t(),
          chains: [[{String.t(), non_neg_integer()}]]
        }

  @doc "Indexes the elements and links of a map for `of/2`."
  @spec index([Element.t()], [SdmapSdk.Link.t()]) :: index()
  def index(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})

    tables =
      for e <- elements,
          table?(e),
          into: %{},
          do: {table_key(e, e.attributes["contract"]["address"]), e.id}

    named = %{by_id: by_id, tables: tables, suffixes: suffixes(tables)}

    maps = links |> Enum.filter(&(&1.type == "maps")) |> Enum.sort_by(&{&1.from, &1.to})

    derives =
      links
      |> Enum.filter(&(&1.type == "derives" and by_id[&1.from] != nil))
      |> Enum.sort_by(&{&1.to, &1.from})

    Map.merge(named, %{
      referred_by: referred_by(named),
      halves: halves(elements),
      maps_to: own_tables(maps),
      maps_all:
        maps
        |> Enum.reject(&(&1.attributes["collection"] == true))
        |> Enum.group_by(& &1.from, & &1.to),
      mapped_by: maps |> Enum.group_by(& &1.to, & &1.from),
      map_fields: Map.new(maps, &{&1.from, List.wrap(&1.attributes["fields"])}),
      map_links: Enum.group_by(maps, & &1.from, &{&1.to, List.wrap(&1.attributes["fields"])}),
      derived: Enum.group_by(derives, & &1.to, &{&1.from, List.wrap(&1.attributes["fields"])}),
      resolve: Structure.resolver(elements, links)
    })
  end

  # The tables by each end of their address after a dot, such as `orders` of
  # `shop.orders`, with their namespace.
  defp suffixes(tables) do
    for {{ns, address}, id} <- tables, {at, 1} <- :binary.matches(address, ".") do
      {{ns, binary_part(address, at + 1, byte_size(address) - at - 1)}, id}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The tables that refer to each table.
  defp referred_by(index) do
    for({_, id} <- index.tables, ref <- out_refs(id, index), ref != id, do: {ref, id})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @typedoc "The label of a kind of nodes, and its element's id if the map has it."
  @type graph_end :: {String.t(), String.t() | nil} | nil

  @doc """
  What each kind of relationships of the graph databases joins: its id, and
  the nodes it goes from and to, by its name; an end is `nil` if it is not known.
  """
  @spec ends([Element.t()]) :: [{String.t(), graph_end(), graph_end()}]
  def ends(elements) do
    graphs = Enum.filter(elements, &graph?/1)
    ids = Map.new(graphs, &{table_key(&1, &1.attributes["contract"]["address"]), &1.id})

    find = fn r, label ->
      if is_binary(label), do: {label, ids[table_key(r, Contract.node_address(label))]}
    end

    for %{attributes: %{"graph" => %{"ends" => ends}}} = r when is_list(ends) <- graphs,
        %{} = e <- ends do
      {r.name, {r.id, find.(r, e["from"]), find.(r, e["to"])}}
    end
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(&elem(&1, 1))
  end

  # For each kind of nodes and relationships of a graph, those it meets.
  defp halves(elements) do
    for {r, from, to} <- ends(elements),
        {{_, node}, half} when node != nil <- [{from, :from}, {to, :to}],
        pair <- [{r, {node, half}}, {node, {r, half}}] do
      pair
    end
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The own table of each class: of its maps links (not those of a
  # collection), the one with the most fields the class declares itself,
  # so that a subclass of a `JOINED` hierarchy has its own table rather
  # than the root's; the first by id on a tie.
  defp own_tables(maps) do
    maps
    |> Enum.group_by(& &1.from)
    |> Map.new(fn {from, links} ->
      plain = Enum.reject(links, &(&1.attributes["collection"] == true))
      candidates = if plain == [], do: links, else: plain

      own =
        Enum.min_by(candidates, fn l ->
          declared = Enum.count(List.wrap(l.attributes["fields"]), &(&1["declared_in"] == nil))
          {-declared, l.to}
        end)

      {from, own.to}
    end)
  end

  @doc "The data model of a table or of a kind of graph data, or `nil` for any other element."
  @spec of(String.t(), index()) :: t() | nil
  def of(id, index) do
    case index.by_id[id] do
      %Element{} = table -> if table?(table) or graph?(table), do: build(table, index)
      _ -> nil
    end
  end

  defp table?(%Element{type: "dataset", attributes: %{"shape" => "table"}}), do: true
  defp table?(_), do: false

  # The members that the technology of a table defines (`columns`, …).
  defp own(table), do: table.attributes[table.attributes["contract"]["technology"]] || %{}

  defp graph?(e), do: Build.graph(e) != nil

  defp table_key(e, address), do: {e.attributes["contract"]["namespace"], address}

  ## Building

  defp build(table, index) do
    left = if graph?(table), do: graph(table, index), else: database(table, index)
    right = application(table, index)
    model = compose(left, right, index)
    Map.put(model, :chains, chains(model.nodes, index))
  end

  ## Chains

  # The members that stand for the same data, joined: a column and the
  # field that `maps` to it (an embedded one by its path, `price.amount`:
  # `amount` of the embeddable), and a derived property and the field at
  # the end of its path (`customer.name`: `name` of the customer, not
  # `customer`, which would join every column and property that goes
  # through it). A property computed by an expression from several fields
  # joins the chain of each, without joining them to each other: it is in
  # all of them. Each chain has at least two members; chains and their
  # members are sorted.
  defp chains(nodes, index) do
    members =
      for n <- nodes,
          {m, i} <- Enum.with_index(n.members),
          into: %{},
          do: {{n.id, String.trim_leading(m.name, "/")}, {n.id, i}}

    ids = MapSet.new(nodes, & &1.id)
    keys = for n <- nodes, e = index.by_id[n.id], e != nil, into: %{}, do: {e.key, n.id}

    {computed, plain} =
      derived_pairs(nodes, ids, members, index) |> Enum.split_with(&match?({:computed, _}, &1))

    joined = components(mapped_pairs(nodes, ids, keys, members, index) ++ plain)
    chain_of = for {c, i} <- Enum.with_index(joined), p <- c, into: %{}, do: {p, i}

    # A source in no chain yet starts one of its own.
    {joined, chain_of} =
      Enum.reduce(computed, {joined, chain_of}, fn {:computed, [_own, source]}, {js, co} ->
        if Map.has_key?(co, source),
          do: {js, co},
          else: {js ++ [[source]], Map.put(co, source, length(js))}
      end)

    extra =
      Enum.group_by(computed, fn {:computed, [_, source]} -> chain_of[source] end, fn
        {:computed, [own, _]} -> own
      end)

    joined
    |> Enum.with_index()
    |> Enum.map(fn {c, i} -> Enum.sort(Enum.uniq(c ++ Map.get(extra, i, []))) end)
    |> Enum.filter(&(length(&1) > 1))
    |> Enum.sort()
  end

  defp mapped_pairs(nodes, ids, keys, members, index) do
    for n <- nodes,
        {table, fields} <- Map.get(index.map_links, n.id, []),
        MapSet.member?(ids, table),
        %{"field" => field, "column" => column} = f <- fields,
        column_point = members[{table, column}],
        column_point != nil,
        owner = (f["declared_in"] && keys[f["declared_in"]]) || n.id,
        point = last_member(owner, field, members, index),
        point != nil,
        do: [column_point, point]
  end

  defp derived_pairs(nodes, ids, members, index) do
    for n <- nodes,
        {projection, fields} <- Map.get(index.derived, n.id, []),
        MapSet.member?(ids, projection),
        %{"field" => field, "path" => path} = f <- fields,
        own = members[{projection, field}],
        own != nil,
        point = last_member(n.id, path, members, index),
        point != nil,
        do: if(f["expression"], do: {:computed, [own, point]}, else: [own, point])
  end

  # The member at the end of a path of fields from a class's box, or nil
  # if a field on the way has no member.
  defp last_member(class, path, members, index),
    do: walk(class, String.split(path, "."), members, index)

  defp walk(class, [field], members, _index), do: members[{class, field}]

  defp walk(class, [field | rest], members, index) do
    if Map.has_key?(members, {class, field}),
      do: walk(field_class(class, field, index), rest, members, index)
  end

  defp field_class(class_id, field, index) do
    with %Element{} = class <- index.by_id[class_id],
         %{"type" => type} <- Enum.find(class.attributes["fields"] || [], &(&1["name"] == field)),
         %Element{id: id} <- index.resolve.({:key, type}) do
      id
    else
      _ -> nil
    end
  end

  # The connected components of the graph of the pairs.
  defp components(pairs) do
    graph =
      Enum.reduce(pairs, %{}, fn [a, b], g ->
        g |> Map.update(a, [b], &[b | &1]) |> Map.update(b, [a], &[a | &1])
      end)

    graph
    |> Map.keys()
    |> Enum.sort()
    |> Enum.reduce({[], MapSet.new()}, fn p, {acc, seen} ->
      if MapSet.member?(seen, p) do
        {acc, seen}
      else
        component = reach_points([p], graph, MapSet.new([p]))
        {[MapSet.to_list(component) | acc], MapSet.union(seen, component)}
      end
    end)
    |> elem(0)
  end

  defp reach_points([], _graph, seen), do: seen

  defp reach_points([p | rest], graph, seen) do
    new = graph |> Map.get(p, []) |> Enum.reject(&MapSet.member?(seen, &1))
    reach_points(rest ++ new, graph, Enum.into(new, seen))
  end

  # The tables, breadth first through foreign keys both ways.
  defp database(root, index) do
    refs = fn id ->
      Enum.map(out_refs(id, index), &{&1, id}) ++
        Enum.map(Map.get(index.referred_by, id, []), &{&1, &1})
    end

    {order, links} = reach([root.id], MapSet.new([root.id]), [root.id], [], refs)
    fks = Map.new(order, &{&1, fk_columns(&1, index)})

    nodes =
      for id <- order do
        t = index.by_id[id]
        own = own(t)
        pk = MapSet.new(own["primary_key"] || [])
        fk = fks[id] |> Map.values() |> List.flatten() |> MapSet.new()

        %Node{
          id: id,
          name: t.name,
          element: id,
          stereotype: "table",
          members:
            for(c <- List.wrap(own["columns"]), is_binary(c["name"]), do: column(c, pk, fk))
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

  # The kinds of nodes and relationships, breadth first. Edges point from
  # the box found first (for the layout). That from a relationship's start
  # is a line without a head, so its label marks it until it is laid out.
  defp graph(root, index) do
    meets = &Map.get(index.halves, &1, [])
    {order, _links} = reach([root.id], MapSet.new([root.id]), [root.id], [], meets)
    rank = order |> Enum.with_index() |> Map.new()

    nodes =
      for id <- order do
        e = index.by_id[id]
        {kind, name, members} = Build.graph(e)

        %Node{
          id: id,
          name: name,
          element: id,
          stereotype: kind,
          members:
            for(
              {name, type, id?} <- members,
              do: member(name, type, if(id?, do: ["ID"], else: []))
            )
        }
      end

    edges =
      for a <- order, {b, half} <- meets.(a), rank[b] > rank[a] do
        relationship? = index.by_id[a].attributes["graph"]["kind"] == "relationship"

        %{
          from: a,
          to: b,
          kind: :association,
          role: if(half == :from, do: @start, else: ""),
          multiplicity: nil,
          reverse: relationship? != (half == :to)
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

    member(c["name"], c["type"] && Build.simple_type(to_string(c["type"])), marks)
  end

  defp member(name, type, marks) do
    type = if marks == [], do: type, else: "#{type} {#{Enum.join(marks, ", ")}}"
    %{name: name, type: type, visibility: nil, result: false}
  end

  # `refs` gives what a table refers to and is referred to by, each with
  # what to say about the link.
  defp reach([], _seen, order, links, _refs), do: {Enum.reverse(order), Enum.reverse(links)}

  defp reach([id | queue], seen, order, links, refs) do
    found =
      refs.(id)
      |> Enum.reject(fn {other, _} -> other == id end)
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.sort()

    {queue, seen, order, links} =
      Enum.reduce(found, {queue, seen, order, links}, fn {other, holder}, {q, s, o, l} ->
        if MapSet.member?(s, other) or length(o) >= @max_tables,
          do: {q, s, o, l},
          else: {q ++ [other], MapSet.put(s, other), [other | o], [{id, other, holder} | l]}
      end)

    reach(queue, seen, order, links, refs)
  end

  defp out_refs(id, index) do
    t = index.by_id[id]
    ns = t.attributes["contract"]["namespace"]

    for name <- List.wrap(own(t)["references"]),
        is_binary(name),
        ref = index.tables[{ns, name}] || only_named(index, ns, name),
        ref != nil,
        uniq: true,
        do: ref
  end

  defp only_named(index, ns, name) do
    case index.suffixes[{ns, name}] do
      [only] -> only
      _ -> nil
    end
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
    # The entity whose own table it is comes first: in a `JOINED`
    # hierarchy the root's table shows the root, not a subclass.
    case index.mapped_by
         |> Map.get(table.id, [])
         |> Enum.map(&index.by_id[&1])
         |> Enum.reject(&is_nil/1)
         |> Enum.sort_by(&{index.maps_to[&1.id] != table.id, &1.key}) do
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
      |> Enum.filter(&(&1.type == "function" and &1.parent == p.id))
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
    # A node's relationships read best side by side.
    aspect = if graph?(index.by_id[left_s.root]), do: 1.6, else: 0.8
    l = Layout.layout(left_s, aspect: aspect)
    l = %{l | edges: flip(l.edges, left_edges)}

    case right_s do
      nil ->
        %{nodes: left_s.nodes, edges: left_s.edges, layout: l}

      right_s ->
        r = Layout.layout(right_s, aspect: 0.8)
        dx = l.width + @corridor
        r_boxes = Enum.map(r.boxes, &%{&1 | x: &1.x + dx})

        r_edges = Enum.map(r.edges, &shift_edge(&1, dx))

        maps = maps_edges(l, r_boxes, l.edges ++ r_edges, index)

        bottom =
          maps |> Enum.flat_map(& &1.points) |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 0 end)

        layout = %{
          width: dx + r.width,
          height: Enum.max([l.height, r.height, bottom + @f]),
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

  # Edges whose foreign key is at the child point from it to the parent,
  # as do those of a graph whose relationship leads there.
  defp flip(edges, walk_edges) do
    reverse = for(e <- walk_edges, e.reverse, into: MapSet.new(), do: {e.from, e.to})

    Enum.map(edges, fn e ->
      e = if e.label, do: %{e | label: %{e.label | text: String.trim(e.label.text)}}, else: e
      e = if e.label && e.label.text == "", do: %{e | label: nil}, else: e
      e = if e.label && e.label.text == @start, do: %{e | kind: :both, label: nil}, else: e

      if MapSet.member?(reverse, {e.from, e.to}),
        do: %{e | points: Enum.reverse(e.points)},
        else: e
    end)
  end

  # From each entity of the right side to each table on the left that it
  # stores its objects in (not the tables of its collections): out of the
  # entity's left side at its head, into the table's right side near its
  # head, routed around all boxes (see SdmapUml.Structure.Route).
  defp maps_edges(l, r_boxes, drawn, index) do
    tables = Map.new(l.boxes, &{&1.id, &1})
    head = Layout.head()

    pairs =
      for(
        b <- r_boxes,
        t <- Map.get(index.maps_all, b.id, []),
        Map.has_key?(tables, t),
        do: {b, t}
      )
      |> Enum.uniq()
      |> Enum.sort_by(fn {b, t} -> {b.y, b.x, b.id, tables[t].y, t} end)

    # Each line runs from the head of the entity to the side of its table,
    # straight where the two face each other; the lines at one table at
    # least 8 apart.
    finish_y =
      pairs
      |> Enum.group_by(&elem(&1, 1))
      |> Enum.flat_map(fn {t, list} ->
        t = tables[t]

        Enum.map_reduce(list, t.y, fn {b, _} = pair, prev ->
          y = (b.y + div(head, 2)) |> max(prev + 8) |> clamp(t.y + 8, t.y + t.h - 8)
          {{pair_key(pair), y}, y}
        end)
        |> elem(0)
      end)
      |> Map.new()

    requests =
      for {b, t} = pair <- pairs do
        t = tables[t]
        ty = finish_y[pair_key(pair)]
        sy = clamp(ty, b.y + 8, b.y + head - 8)
        %{key: pair_key(pair), start: {b.x, sy, :left}, finish: {t.x + t.w, ty, :right}}
      end

    routes =
      Route.route(l.boxes ++ r_boxes, requests,
        clearance: 20,
        spacing: 12,
        avoid: Enum.map(drawn, & &1.points)
      )

    for {b, t} = pair <- pairs do
      points = routes[pair_key(pair)]
      {lx, ly} = List.last(points)

      %{
        from: b.id,
        to: t,
        kind: :maps,
        points: points,
        label: %{text: "maps", x: lx + 6, y: ly - 6}
      }
    end
  end

  defp pair_key({b, t}), do: {b.id, t}

  defp clamp(v, lo, hi), do: v |> max(lo) |> min(hi)
end
