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

  Between the sides, `maps` joins each entity to the tables that it stores
  its objects in (not those of its collections). An edge to a projection has
  the role `«derive»`.

  Its `chains` join the members that stand for the same data: a column
  and the field that maps to it, and the properties derived from that
  field (a computed property is in the chain of each field it reads), for
  the page to highlight together.

  Each side has at most as many boxes as a class diagram
  (`SdmapUml.Structure.max_nodes/0`), those nearest to the table first;
  `omitted` counts the others that these refer to.

  The result is a pure function of the elements and links. Viewers lay it
  out, the tables left of the classes.
  """

  alias SdmapSdk.{ClassName, Element}
  alias SdmapSpec.Contract
  alias SdmapUml.{Build, Structure}
  alias SdmapUml.Structure.Node

  @start "«start»"

  @typedoc "How nodes and a relationship meet: it starts at them (`:from`) or leads to them (`:to`)."
  @type half :: :from | :to

  @typedoc "What `of/2` needs of the map, built once by `index/2`."
  @type index :: %{
          by_id: %{String.t() => Element.t()},
          tables: %{{String.t() | nil, String.t()} => String.t()},
          suffixes: %{{String.t() | nil, String.t()} => [String.t()]},
          referred_by: %{String.t() => [String.t()]},
          refs: %{String.t() => [String.t()]},
          fks: %{String.t() => %{String.t() => [String.t()]}},
          boxes: %{String.t() => Node.t()},
          places: %{String.t() => %{String.t() => non_neg_integer()}},
          halves: %{String.t() => [{String.t(), half()}]},
          maps_to: %{String.t() => String.t()},
          maps_all: %{String.t() => [String.t()]},
          mapped_by: %{String.t() => [String.t()]},
          map_fields: %{String.t() => [map()]},
          map_links: %{String.t() => [{String.t(), [map()]}]},
          derived: %{String.t() => [{String.t(), [map()]}]},
          methods: %{String.t() => [Element.t()]},
          resolve: Structure.resolver()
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

    named = Map.put(named, :refs, Map.new(tables, fn {_, id} -> {id, out_refs(id, named)} end))

    named
    |> Map.merge(%{
      referred_by: referred_by(named.refs),
      halves: halves(elements),
      maps_to: own_tables(maps),
      maps_all:
        maps
        |> Enum.reject(&(&1.attributes["collection"] == true))
        |> Enum.group_by(& &1.from, & &1.to),
      mapped_by: maps |> Enum.group_by(& &1.to, & &1.from),
      map_fields: Map.new(maps, &{&1.from, List.wrap(&1.attributes["fields"])}),
      map_links: Enum.group_by(maps, & &1.from, &{&1.to, List.wrap(&1.attributes["fields"])}),
      methods: methods(elements, derives),
      derived: Enum.group_by(derives, & &1.to, &{&1.from, List.wrap(&1.attributes["fields"])}),
      resolve: Structure.resolver(elements, links)
    })
    |> with_boxes()
  end

  # What a table and a class with a table add to every model that they are in,
  # made once: the foreign keys and the box of the table, and the place of each
  # member in the box.
  defp with_boxes(index) do
    fks = Map.new(index.refs, fn {id, _} -> {id, fk_columns(id, index)} end)
    tables = Map.new(fks, fn {id, fks} -> {id, table_box(index.by_id[id], fks)} end)

    classes =
      for {id, _} <- Map.merge(index.map_links, index.derived),
          e = index.by_id[id],
          e != nil,
          {box, _targets} = Structure.part(e, index.resolve),
          into: %{},
          do: {id, places(box)}

    places = Map.new(tables, fn {id, box} -> {id, places(box)} end)
    Map.merge(index, %{fks: fks, boxes: tables, places: Map.merge(classes, places)})
  end

  defp places(box) do
    for {m, i} <- Enum.with_index(box.members),
        into: %{},
        do: {String.trim_leading(m.name, "/"), i}
  end

  # The methods of each projection, by key.
  defp methods(elements, derives) do
    projections = MapSet.new(derives, & &1.from)

    for(%{type: "function", parent: p} = e <- elements, MapSet.member?(projections, p), do: e)
    |> Enum.sort_by(& &1.key)
    |> Enum.group_by(& &1.parent)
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
  defp referred_by(refs) do
    for({id, others} <- refs, ref <- others, ref != id, do: {ref, id})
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
  @spec of(String.t(), index()) :: Structure.t() | nil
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
    right = application(table, index) || %{nodes: [], edges: [], omitted: 0}
    nodes = left.nodes ++ right.nodes

    %Structure{
      left
      | nodes: nodes,
        edges: left.edges ++ right.edges,
        omitted: left.omitted + right.omitted,
        sides: {length(left.nodes), if(graph?(table), do: :graph, else: :tables)},
        maps: maps(left.nodes, right.nodes, index),
        chains: chains(nodes, index)
    }
  end

  # Each class with each table that it stores its objects in (not the
  # tables of its collections).
  defp maps(tables, classes, index) do
    ids = MapSet.new(tables, & &1.id)

    for(
      c <- classes,
      t <- Map.get(index.maps_all, c.id, []),
      MapSet.member?(ids, t),
      do: {c.id, t}
    )
    |> Enum.uniq()
    |> Enum.sort()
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
    # The box of a projection has only its derived properties.
    members =
      for n <- nodes, into: %{} do
        {n.id, (n.stereotype != "projection" && index.places[n.id]) || places(n)}
      end

    keys = for n <- nodes, e = index.by_id[n.id], e != nil, into: %{}, do: {e.key, n.id}

    {computed, plain} =
      derived_pairs(nodes, members, index) |> Enum.split_with(&match?({:computed, _}, &1))

    joined = components(mapped_pairs(nodes, keys, members, index) ++ plain)
    chain_of = for {c, i} <- Enum.with_index(joined), p <- c, into: %{}, do: {p, i}

    # A source in no chain yet starts one of its own.
    alone =
      for({:computed, [_own, source]} <- computed, not is_map_key(chain_of, source), do: source)
      |> Enum.uniq()

    chain_of =
      for {source, i} <- Enum.with_index(alone, length(joined)),
          into: chain_of,
          do: {source, i}

    extra =
      Enum.group_by(computed, fn {:computed, [_, source]} -> chain_of[source] end, fn
        {:computed, [own, _]} -> own
      end)

    (joined ++ Enum.map(alone, &[&1]))
    |> Enum.with_index()
    |> Enum.map(fn {c, i} -> Enum.sort(Enum.uniq(c ++ Map.get(extra, i, []))) end)
    |> Enum.filter(&(length(&1) > 1))
    |> Enum.sort()
  end

  defp mapped_pairs(nodes, keys, members, index) do
    for n <- nodes,
        {table, fields} <- Map.get(index.map_links, n.id, []),
        columns = members[table],
        columns != nil,
        %{"field" => field, "column" => column} = f <- fields,
        at = columns[column],
        at != nil,
        owner = (f["declared_in"] && keys[f["declared_in"]]) || n.id,
        point = last_member(owner, field, members, index),
        point != nil,
        do: [{table, at}, point]
  end

  defp derived_pairs(nodes, members, index) do
    for n <- nodes,
        {projection, fields} <- Map.get(index.derived, n.id, []),
        properties = members[projection],
        properties != nil,
        %{"field" => field, "path" => path} = f <- fields,
        at = properties[field],
        at != nil,
        own = {projection, at},
        point = last_member(n.id, path, members, index),
        point != nil,
        do: if(f["expression"], do: {:computed, [own, point]}, else: [own, point])
  end

  # The member at the end of a path of fields from a class's box, or nil
  # if a field on the way has no member.
  defp last_member(class, path, members, index),
    do: walk(class, String.split(path, "."), members, index)

  defp walk(class, [field], members, _index) do
    at = members[class][field]
    at && {class, at}
  end

  defp walk(class, [field | rest], members, index) do
    if members[class][field],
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
    reach_points(new ++ rest, graph, Enum.into(new, seen))
  end

  # The tables, breadth first through foreign keys both ways.
  defp database(root, index) do
    refs = fn id ->
      Enum.map(Map.get(index.refs, id, []), &{&1, id}) ++
        Enum.map(Map.get(index.referred_by, id, []), &{&1, &1})
    end

    {order, links, omitted} = reach(root.id, refs)

    # Edges point the way the walk found them (for the layout); `reverse`
    # says that the foreign key is at the other end.
    edges =
      for {parent, child, holder} <- links do
        target = if holder == parent, do: child, else: parent
        role = index.fks[holder] |> Map.get(target, []) |> List.first()

        %{
          from: parent,
          to: child,
          kind: :association,
          role: role || "",
          multiplicity: nil,
          reverse: holder != parent
        }
      end

    nodes = Enum.map(order, &index.boxes[&1])
    %Structure{root: root.id, nodes: nodes, edges: edges, omitted: omitted}
  end

  defp table_box(table, fks) do
    own = own(table)
    pk = MapSet.new(own["primary_key"] || [])
    fk = fks |> Map.values() |> List.flatten() |> MapSet.new()

    %Node{
      id: table.id,
      name: Contract.shown_name(table),
      element: table.id,
      stereotype: "table",
      members: for(c <- List.wrap(own["columns"]), is_binary(c["name"]), do: column(c, pk, fk))
    }
  end

  # The kinds of nodes and relationships, breadth first. Edges point from
  # the box found first (for the layout). That from a relationship's start
  # is a line without a head, so its label marks it until it is laid out.
  defp graph(root, index) do
    meets = &Map.get(index.halves, &1, [])
    {order, _links, omitted} = reach(root.id, meets)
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

    %Structure{root: root.id, nodes: nodes, edges: edges, omitted: omitted}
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

  # The tables that `root` leads to, breadth first, the way to each, and how many
  # are left out. `refs` gives what a table refers to and is referred to by,
  # each with what to say about the link.
  defp reach(root, refs), do: reach([root], [], %{root => true}, {[root], [], 1, 0}, refs)

  # `later` are the tables to go on from after those of `now`, the last one first.
  defp reach([], [], _seen, {order, links, _count, omitted}, _refs),
    do: {Enum.reverse(order), Enum.reverse(links), omitted}

  defp reach([], later, seen, found, refs), do: reach(Enum.reverse(later), [], seen, found, refs)

  defp reach([id | now], later, seen, found, refs) do
    others =
      refs.(id)
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.reject(fn {other, _} -> is_map_key(seen, other) end)
      |> Enum.sort()

    {later, found} =
      Enum.reduce(others, {later, found}, fn {other, holder},
                                             {later, {order, links, n, omitted}} ->
        if n < Structure.max_nodes(),
          do: {[other | later], {[other | order], [{id, other, holder} | links], n + 1, omitted}},
          else: {later, {order, links, n, omitted + 1}}
      end)

    seen = for {other, _} <- others, into: seen, do: {other, true}
    reach(now, later, seen, found, refs)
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
      whole: ClassName.dotted(p.key),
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
      index.methods |> Map.get(p.id, []) |> Enum.find_value(&accessor_type(&1, accessors))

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
end
