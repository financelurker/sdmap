# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.Uml do
  @moduledoc """
  The files of the UML view: the map's nested UML diagrams, laid out by
  `SdmUml.Layout`, split into one file per diagram so that the page loads
  only what is on screen.

    * `uml/map.js`: the map's name, sources, views, the root boxes and the
      text metrics of the layout
    * `uml/d/<box>.js`: the inner diagram of one box: its boxes (without
      their own inner diagrams), the edges between them, the details and
      links of the elements shown in it, and its Mermaid text
    * `uml/search.js`: the name, type, key and location of every element
      shown, loaded when the search or a link is first used
    * `uml/f/<box>.js`: the activities of the behaviours of a bean and of
      the helpers they reach (see `SdmWebmap.Activity`), loaded when the
      page draws one of them, with the data structures of the messages
      they name, laid out (see `structure_json/2`), if any
    * `uml/s/<method>.js`: the data structure of a method that takes or
      gives classes of the map (`SdmUml.Structure`), laid out, loaded when
      the page draws it under a message to that method

  A data structure with estimates gets the levels `similar ≈` and
  `family` (see `SdmWebmap.Similar`).

  A box with levels (such as a Spring bean, see `SdmUml.Layout.Box`)
  lists them under `levels`, and each level has a `d/<level>.js` of its
  own, named after the level's id, which the page loads only when the box
  shows that level. Elements shown only on a level (such as the class of a
  bean) are located through the level's file, and their links are those of
  the full map.

  These files are written once per view of the map (see `SdmUml.View`):
  for the first view in `uml/`, for each other one in `uml/v/<view>/`.
  `map.js` lists all views with their folders, so the page can switch
  between them. An element that represents another one, or is represented
  by one, names its counterpart in the other views (`elsewhere`: view,
  type, key and name), so the page can jump there.

  Each file is a script that hands its data to a function of the page
  (`SDM_UML.map`, `SDM_UML.diagram`, `SDM_UML.search`, `SDM_UML.flows`), because pages
  opened from disk may load scripts but not fetch files. A box's file is
  named after a digest of the box's id, so names are stable and safe.

  Elements are referred to by their number: their position in the search
  index, which lists the shown elements by name and id. An element's
  location is the list of box files from a root down to the box that shows
  it, and whether it is a member line of that box (a field, method,
  column, key, endpoint or job) rather than the box itself.
  """

  alias SdmSpec.CanonicalJson
  alias SdmUml.Layout
  alias SdmUml.Layout.{Box, Line, Path}
  alias SdmWebmap.Activity

  # The element attributes that the page shows; any other attribute an
  # analyzer recorded stays out of the page.
  @shown_attributes ~w(kind access super interfaces annotations source_file fields parameters
                       returns layout purl group artifact version main_class start_class path size
                       view_name media_type defined_in profiles contract http java sql schedule kafka
                       amqp jms grpc spring flyway jpa required secret env jvm_property
                       argument file)

  @doc "The files of the UML view, as `{path, iodata}` pairs."
  @spec files(SdmSdk.Output.Input.t()) :: [{String.t(), iodata()}]
  def files(input) do
    views = views(input)
    bases = for {v, i} <- Enum.with_index(views), do: {v.name, base(v, i)}
    projected = for v <- views, do: {v, SdmUml.view(input.elements, input.links, v)}

    shown_in =
      for {v, {elements, _}} <- projected, into: %{}, do: {v.name, MapSet.new(elements, & &1.id)}

    represents = for %{type: "represents"} = l <- input.links, do: l
    structure_levels = SdmWebmap.Similar.levels(input)
    structure_cards = SdmWebmap.Similar.cards(input)
    by_id = Map.new(input.elements, &{&1.id, &1})

    for {v, {elements, links}} <- projected do
      others = %{
        views: for({name, base} <- bases, do: %{"name" => name, "base" => base}),
        view: v.name,
        base: Map.new(bases)[v.name],
        cross: cross(v.name, views, shown_in, represents, by_id),
        similar: similar(input.inferences),
        structure_levels: structure_levels,
        structure_cards: structure_cards,
        full: {input.elements, input.links}
      }

      view_files(%{input | elements: elements, links: links}, others)
    end
    |> Enum.concat()
  end

  # Without views from the core (an older core), the code as it is.
  defp views(%{views: []} = input) do
    layers = input.elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
    [%{name: "code", layers: layers, abstractions: []}]
  end

  defp views(input), do: input.views

  # The first view's files are in uml/, the page loads its map.js; the
  # others' in uml/v/<name>/.
  defp base(_view, 0), do: "uml/"
  defp base(view, _i), do: "uml/v/#{view.name}/"

  # For the elements of this view that represent others or are represented,
  # the counterpart in another view that shows it: element id → list of
  # [view, type, key, name], by view order. Counterparts are found along
  # the whole chain of representers, so a gRPC service names the class
  # that its bean represents.
  defp cross(name, views, shown_in, represents, by_id) do
    here = shown_in[name]

    pairs =
      represents
      |> chain_pairs()
      |> Enum.filter(fn {id, other} ->
        MapSet.member?(here, id) and Map.has_key?(by_id, other)
      end)

    for {id, other} <- pairs,
        v <- views,
        v.name != name,
        MapSet.member?(shown_in[v.name], other),
        not MapSet.member?(here, other) do
      o = by_id[other]
      {id, [v.name, o.type, o.key, o.name]}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, refs} -> {id, refs |> Enum.uniq() |> Enum.take(20)} end)
  end

  # For each element that an inference of kind `similar` names: the other
  # element, the value and the field pairs, this element's field first, as
  # [other id, value, [[field, other field, value], ...]], the highest value
  # first, then by inference id.
  defp similar(inferences) do
    for %{kind: "similar", elements: [a, b]} = i <- inferences,
        {id, other, mine, theirs} <- [{a, b, "first", "second"}, {b, a, "second", "first"}] do
      pairs =
        for f <- Map.get(i.attributes, "fields", []),
            do: [f[mine], f[theirs], f["value"]]

      {id, {-i.value, i.id}, [other, i.value, pairs]}
    end
    |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
    |> Map.new(fn {id, list} -> {id, list |> Enum.sort() |> Enum.map(&elem(&1, 1))} end)
  end

  # Each element that is represented, paired with every representer above
  # it on its chain, both ways round, in the order of the links. The walk
  # is bounded, so a broken map cannot hang it.
  defp chain_pairs(represents) do
    up = Map.new(represents, &{&1.to, &1.from})

    Enum.flat_map(represents, fn l ->
      for above <- above(l.from, up, [l.from], map_size(up)),
          pair <- [{l.to, above}, {above, l.to}],
          do: pair
    end)
  end

  defp above(_id, _up, acc, 0), do: Enum.reverse(acc)

  defp above(id, up, acc, steps) do
    case Map.fetch(up, id) do
      {:ok, next} -> above(next, up, [next | acc], steps - 1)
      :error -> Enum.reverse(acc)
    end
  end

  defp view_files(input, others) do
    {full_elements, full_links} = others.full

    roots =
      input.elements
      |> SdmUml.diagrams(input.links, others.full)
      |> SdmWebmap.Similar.add(others.structure_levels)

    layout = Layout.layout(roots)
    mermaid = roots |> SdmUml.mermaid() |> Map.new(&{&1.node, &1.text})
    in_view = Map.new(input.elements, &{&1.id, &1})
    # Elements shown only on a lower level of a box (such as the class of a
    # bean) are not in the view, but in the full map.
    by_id = full_elements |> Map.new(&{&1.id, &1}) |> Map.merge(in_view)

    boxes = Enum.flat_map(layout.boxes, &walk(&1, []))
    hashes = hashes(boxes)
    locations = locations(boxes, hashes)

    numbers =
      by_id
      |> Map.values()
      |> Enum.filter(&Map.has_key?(locations, &1.id))
      |> Enum.sort_by(&{&1.name, &1.id})
      |> Enum.with_index()
      |> Map.new(fn {e, i} -> {e.id, i} end)

    # Their links are those of the full map.
    on_levels = for {id, _} <- numbers, not Map.has_key?(in_view, id), into: MapSet.new(), do: id

    level_links =
      for l <- full_links,
          MapSet.member?(on_levels, l.from) or MapSet.member?(on_levels, l.to),
          do: l

    beans = beans(full_links, numbers)
    builders = SdmUml.Prepare.builders(full_elements)
    resolve = SdmUml.Structure.resolver(full_elements, full_links)
    structures = method_structures(numbers, by_id, resolve)
    implementations = SdmUml.Sequence.implementations(full_elements, full_links)
    lineage = SdmWebmap.Lineage.flows(full_elements, full_links, implementations)
    used_in = used_in(numbers, by_id, resolve, structures)

    ctx = %{
      hashes: hashes,
      by_id: by_id,
      numbers: numbers,
      links: links(input.links ++ level_links, numbers),
      shown: @shown_attributes,
      mermaid: mermaid,
      ids: Map.new(numbers, fn {id, n} -> {n, id} end),
      calls:
        calls(
          full_links,
          by_id,
          numbers,
          beans,
          SdmUml.Sequence.dispatches(full_elements, full_links),
          builders
        ),
      entries: entries(full_elements, full_links, numbers, beans),
      cross: others.cross,
      similar: others.similar,
      cards: others.structure_cards,
      flow_boxes: MapSet.new(),
      builders: builders,
      structures: structures
    }

    {flows, classes} = flows(boxes, ctx, beans, full_links)
    ctx = %{ctx | flow_boxes: flows |> Enum.map(&elem(&1, 0)) |> MapSet.new()}

    map = %{
      "name" => input.name,
      "sources" => Enum.map(input.sources, &source/1),
      "views" => others.views,
      "view" => others.view,
      "world" => [layout.width, layout.height],
      "metrics" => %{
        "font_size" => Layout.font_size(),
        "char_width" => Layout.char_width(),
        "line_height" => Layout.line_height(),
        "scale" => Layout.scale(),
        "padding" => Layout.padding()
      },
      "roots" => Enum.map(layout.boxes, &box_json(&1, ctx)),
      "activities" => flows != [],
      "levels" => level_names(boxes),
      "elements" => elements(layout.boxes, ctx),
      "mermaid" => leaf_mermaid(layout.boxes, ctx),
      "element_files" => element_numbers(lineage, used_in, numbers)
    }

    diagrams =
      for {%Box{inner: inner} = box, _chain} <- boxes, inner != nil do
        {"#{others.base}d/#{hashes[box.id]}.js",
         script("diagram", [hashes[box.id], diagram(box, ctx)])}
      end

    flow_files =
      for {id, activities} <- flows do
        {"#{others.base}f/#{hashes[id]}.js",
         script("flows", flows_args(hashes[id], activities, resolve, numbers))}
      end

    class_files =
      for {"c-" <> hash = file, activities} <- classes do
        {"#{others.base}c/#{hash}.js",
         script("flows", flows_args(file, activities, resolve, numbers))}
      end

    structure_files =
      for {_id, {hash, json, _elements}} <- structures do
        {"#{others.base}s/#{hash}.js", script("structure", [hash, json])}
      end

    element_files =
      for n <- element_numbers(lineage, used_in, numbers) do
        id = ctx.ids[n]
        json = element_flow(id, Map.get(lineage, id), Map.get(used_in, id, []), ctx)
        {"#{others.base}e/#{n}.js", script("element", [n, json])}
      end

    search = search(by_id, numbers, locations, level_places(boxes, hashes))

    [
      {"#{others.base}map.js", script("map", [map])},
      {"#{others.base}search.js", script("search", [search])}
    ] ++ Enum.sort(diagrams ++ flow_files ++ class_files ++ structure_files ++ element_files)
  end

  # The arguments of a file of activities: its name, the activities, and
  # the laid out structures of the data types their effects name, by key,
  # if there are any.
  defp flows_args(name, activities, resolve, numbers) do
    structures =
      for key <- activities |> structure_keys(MapSet.new()) |> Enum.sort(),
          %SdmSdk.Element{type: "data_type"} = e <- [resolve.({:key, key})],
          s = SdmUml.Structure.of(e, resolve),
          into: %{},
          do: {key, structure_json(s, e.name, numbers)}

    if structures == %{}, do: [name, activities], else: [name, activities, structures]
  end

  # The structures of the methods shown, laid out, by method id, each with
  # the name of its file (a digest of the method's id) and the ids of the
  # elements it shows.
  defp method_structures(numbers, by_id, resolve) do
    for {id, _n} <- numbers,
        %SdmSdk.Element{type: "method"} = method <- [by_id[id]],
        s = SdmUml.Structure.of(method, resolve),
        s != nil,
        into: %{} do
      title = method.name |> String.split("(", parts: 2) |> hd()
      elements = for n <- s.nodes, n.element != nil and n.element != id, do: n.element

      {id,
       {binary_part(SdmSpec.Id.digest(id), 0, 20), structure_json(s, title, numbers), elements}}
    end
  end

  @doc """
  A data structure (`SdmUml.Structure`) laid out
  (`SdmUml.Structure.Layout`), as the page draws it: its title, size,
  boxes as `[x, y, w, h, stereotype, name, members, root, refs, number,
  targets]` (each member as its text with visibility, `refs` the indices
  of the members with an association, `number` that of the box's element
  in `numbers`, or `nil`, `targets` `[index, number]` for each member
  whose association ends at an element with a number), edges as `[kind, points, label]` with the points
  flat and the label as `[text, x, y]` or `nil`, and how many classes were
  left out.
  """
  @spec structure_json(SdmUml.Structure.t(), String.t(), %{String.t() => non_neg_integer()}) ::
          map()
  def structure_json(%SdmUml.Structure{} = s, title, numbers \\ %{}) do
    alias SdmUml.Structure.Layout, as: StructureLayout
    layout = StructureLayout.layout(s)
    nodes = Map.new(s.nodes, &{&1.id, &1})

    roles =
      s.edges |> Enum.filter(&(&1.kind == :association)) |> Enum.group_by(& &1.from, & &1.role)

    %{
      "title" => title,
      "size" => [layout.width, layout.height],
      "boxes" =>
        for b <- layout.boxes do
          n = nodes[b.id]
          own = Map.get(roles, b.id, [])

          [
            b.x,
            b.y,
            b.w,
            b.h,
            n.stereotype,
            n.name,
            Enum.map(n.members, &((&1.visibility || "") <> StructureLayout.member_text(&1))),
            if(b.root, do: 1, else: 0),
            for({m, i} <- Enum.with_index(n.members), role(m) in own, do: i),
            n.element && numbers[n.element],
            targets(n, s, nodes, numbers)
          ]
        end,
      "edges" =>
        for e <- layout.edges do
          [
            Atom.to_string(e.kind),
            Enum.flat_map(e.points, &Tuple.to_list/1),
            e.label && [e.label.text, e.label.x, e.label.y]
          ]
        end,
      "more" => s.omitted
    }
  end

  # The member and the element number of each association of a box, by
  # the index of its member: [[index, number]], for targets with a number.
  defp targets(node, s, nodes, numbers) do
    to =
      for %{kind: :association, from: f, role: r, to: t} <- s.edges,
          f == node.id,
          into: %{},
          do: {r, t}

    for {m, i} <- Enum.with_index(node.members),
        t = to[role(m)],
        t != nil,
        n = nodes[t].element && numbers[nodes[t].element],
        n != nil,
        do: [i, n]
  end

  defp role(%{result: true}), do: "result"
  defp role(%{name: name}), do: name

  # The keys of the structures that effects in the activities name: the
  # sixth field of an effect of shape `message`.
  defp structure_keys([_name, _tech, "message", dir, deep, key], acc)
       when dir in ["in", "out"] and deep in [0, 1] and is_binary(key),
       do: MapSet.put(acc, key)

  defp structure_keys([_name, _tech, "message", dir, deep, key, n], acc)
       when dir in ["in", "out"] and deep in [0, 1] and is_binary(key) and is_integer(n),
       do: MapSet.put(acc, key)

  defp structure_keys(list, acc) when is_list(list), do: Enum.reduce(list, acc, &structure_keys/2)

  defp structure_keys(map, acc) when is_map(map),
    do: map |> Map.values() |> Enum.reduce(acc, &structure_keys/2)

  defp structure_keys(_other, acc), do: acc

  # The activities of the behaviours of each bean (see `SdmWebmap.Activity`),
  # by the bean's box: those of their methods, by element number; also
  # those of the bean's
  # methods that are no behaviours but that code outside the bean calls.
  # Beans without any are left out. And the activities of the methods of
  # classes that are no beans that they reach, by the file of each class.
  defp flows(boxes, ctx, beans, full_links) do
    behaviours =
      for {%Box{behaviours: %{items: items}}, _} <- boxes,
          item <- items,
          into: MapSet.new(),
          do: item.element

    implementations = SdmUml.Sequence.implementations(Map.values(ctx.by_id), full_links)
    called = called_from_outside(full_links, ctx, beans, behaviours, implementations)

    by_key =
      ctx.by_id
      |> Map.values()
      |> Enum.filter(&(&1.type in ["class", "method"]))
      |> Enum.sort_by(& &1.id)
      |> Map.new(&{&1.key, &1})

    env = %{
      by_key: by_key,
      by_id: ctx.by_id,
      numbers: ctx.numbers,
      ids: ctx.ids,
      beans: beans,
      behaviours: behaviours,
      roots:
        for(
          %{type: "package", key: k} <- Map.values(ctx.by_id),
          into: MapSet.new(),
          do: Activity.root(k)
        ),
      calls: ctx.calls,
      links: ctx.links,
      builders: ctx.builders,
      files: activity_files(boxes, ctx, called),
      classes: class_files(ctx.by_id, full_links),
      calling: calling(full_links, ctx.by_id),
      implementations: implementations,
      effects: Activity.effects(full_links, ctx.by_id, implementations),
      offered: Activity.offered(full_links, ctx.by_id)
    }

    found =
      for {%Box{} = box, _} <- boxes,
          own = box.element && ctx.numbers[box.element],
          items = behaviour_items(box),
          extra = Map.get(called, own, []),
          items != [] or extra != [],
          {activities, outside} = activities(items, extra, own, env, ctx),
          activities != %{} do
        {box.id, activities, outside}
      end

    outside =
      found
      |> Enum.flat_map(&elem(&1, 2))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.id)

    {Enum.map(found, fn {id, activities, _} -> {id, activities} end),
     outside |> Activity.classes(env) |> Enum.sort()}
  end

  # The file of each class that has methods with a control flow and that
  # no bean represents (see `SdmWebmap.Activity.class_file/2`): `c-` and
  # a digest of its id.
  defp class_files(by_id, full_links) do
    beans = for %{type: "represents", to: to} <- full_links, into: MapSet.new(), do: to

    for {_, %{type: "method", parent: parent, attributes: attributes}} <- by_id,
        is_binary(parent) and is_map(Map.get(attributes, "control_flow")),
        not MapSet.member?(beans, parent),
        match?(%{type: "class"}, by_id[parent]),
        uniq: true,
        into: %{},
        do: {parent, "c-" <> binary_part(SdmSpec.Id.digest(parent), 0, 20)}
  end

  defp behaviour_items(%Box{behaviours: %{items: items}}), do: items
  defp behaviour_items(%Box{}), do: []

  # The methods of beans that are no behaviours (nor serve an entry), that
  # have a control flow, and that a method outside their bean calls, also
  # through dispatch: by the number of the bean.
  defp called_from_outside(full_links, ctx, beans, behaviours, implementations) do
    bean_of = fn id ->
      case ctx.by_id[id] do
        %{type: "method", parent: parent} when is_binary(parent) ->
          beans[ctx.numbers[parent]]

        _ ->
          nil
      end
    end

    found =
      for %{type: "calls", from: from, to: to} <- full_links,
          callee <- [ctx.by_id[to] | Map.get(implementations, to, [])],
          callee != nil,
          bean = bean_of.(callee.id),
          bean != nil and bean != bean_of.(from),
          not MapSet.member?(behaviours, callee.id),
          is_map(Map.get(callee.attributes, "control_flow")),
          do: {bean, callee}

    found
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {bean, methods} ->
      {bean, methods |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)}
    end)
  end

  # The methods that call a method of the application.
  defp calling(full_links, by_id) do
    for %{type: "calls", from: from, to: to} <- full_links,
        match?(%{type: "method"}, by_id[to]),
        into: MapSet.new(),
        do: from
  end

  defp activities(items, extra, own, env, ctx) do
    items
    |> Enum.flat_map(&shown_methods(&1, ctx))
    |> Enum.concat(extra)
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(& &1.id)
    |> then(&Activity.bean(&1, env, own))
  end

  # The methods whose activities a behaviour box shows.
  defp shown_methods(item, ctx) do
    for id <- [item.element],
        Map.has_key?(ctx.numbers, id),
        e = ctx.by_id[id],
        e != nil,
        do: e
  end

  # The file (the hash of the bean's box) that holds the activity of each
  # behaviour with a control flow, by element id.
  defp activity_files(boxes, ctx, called) do
    for {%Box{} = box, _} <- boxes,
        own = box.element && ctx.numbers[box.element],
        e <-
          Enum.flat_map(behaviour_items(box), &shown_methods(&1, ctx)) ++
            Map.get(called, own, []),
        is_map(Map.get(e.attributes, "control_flow")),
        into: %{},
        do: {e.id, ctx.hashes[box.id]}
  end

  defp script(function, args) do
    [
      "SDM_UML.",
      function,
      "(",
      Enum.intersperse(Enum.map(args, &CanonicalJson.encode!/1), ","),
      ");\n"
    ]
  end

  defp source(s),
    do: %{
      "id" => s.id,
      "type" => s.type,
      "mode" => Atom.to_string(s.mode),
      "snapshot" => s.snapshot
    }

  # Every box with the ids of the boxes above it, depth first. Each level
  # of a box (see `SdmUml.Layout.Box`) is a box of its own below it, with
  # the box's header and the level's inner diagram, after its children.
  defp walk(%Box{} = box, chain) do
    chain = chain ++ [box.id]

    [{box, chain}] ++
      Enum.flat_map(box.children ++ cards(box), &walk(&1, chain)) ++
      Enum.flat_map(box.levels, &walk(level_box(box, &1), chain))
  end

  # The boxes of the cards of a diagram's lines (see `diagram/2`).
  defp cards(%Box{paths: paths}), do: for(%Path{card: %{box: b}} <- paths, do: b)

  defp level_box(%Box{} = box, level) do
    %Box{
      box
      | id: level.id,
        element: nil,
        lines: level.lines,
        separators: [],
        inner: level.inner,
        children: level.children,
        paths: level.paths,
        relations: level.relations,
        ports: [],
        levels: [],
        state: nil,
        behaviours: nil
    }
  end

  # Digests of box ids as file names; long enough not to collide.
  defp hashes(boxes) do
    hashes =
      Map.new(boxes, fn {box, _} -> {box.id, binary_part(SdmSpec.Id.digest(box.id), 0, 20)} end)

    if map_size(hashes) != hashes |> Map.values() |> Enum.uniq() |> length(),
      do: raise("box file names collide")

    hashes
  end

  # Where each element is shown first: the box files down to its box and
  # whether it is a member line there. A box comes before its children and
  # its lower levels, so a method that a bean shows as a behaviour, such
  # as one that serves an entry, and the contracts beside the bean are
  # found in the bean's box, the highest abstraction, rather than in the
  # class on a lower level.
  defp locations(boxes, hashes) do
    boxes
    |> Enum.flat_map(fn {box, chain} ->
      path = Enum.map(chain, &hashes[&1])
      own = if box.element, do: [{box.element, {path, 0}}], else: []

      own ++
        for(%Line{element: e} <- member_lines(box), e != nil, do: {e, {path, 1}}) ++
        for(e <- region_elements(box), do: {e, {path, 1}})
    end)
    |> Enum.reverse()
    |> Map.new()
  end

  # The contracts in the regions beside a bean.
  defp region_elements(%Box{regions: nil}), do: []

  defp region_elements(%Box{regions: regions}),
    do: for(r <- [regions.left, regions.right], r != nil, c <- r.items, do: c.element)

  # The lines of a box that may name an element: its own lines and the
  # names of its behaviours.
  defp member_lines(%Box{behaviours: nil} = box), do: box.lines
  defp member_lines(%Box{behaviours: bs} = box), do: box.lines ++ Enum.map(bs.items, & &1.line)

  # For each element number: its links out and in to shown elements, as
  # [direction, other element number, link type, heuristic].
  defp links(links, numbers) do
    links
    |> Enum.filter(&(Map.has_key?(numbers, &1.from) and Map.has_key?(numbers, &1.to)))
    |> Enum.flat_map(fn l ->
      h = if Map.get(l.attributes, "heuristic") == true, do: 1, else: 0
      from = numbers[l.from]
      to = numbers[l.to]
      [{from, ["out", to, l.type, h]}, {to, ["in", from, l.type, h]}]
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {n, list} -> {n, Enum.sort(list)} end)
  end

  # For each method: the methods it calls, in order, as [method number,
  # number of the method's class], and the number of the bean that
  # represents that class, if any, for the sequence diagrams of the page
  # and the flows of behaviours. A call of a plain getter or setter (see
  # `SdmUml`), which the page does not show as a method, is ["get" or
  # "set", the field's name, class number] and the bean, if any. The
  # calls of a lambda body (a synthetic method, which the page does not
  # show) count as calls of the method around it. Only shown methods.
  #
  # A dispatched call of an extension point (see
  # `SdmUml.Sequence.dispatches/2`) is ["alt", the called method's name
  # with its class, [the shown methods it may reach, each as a call]],
  # also with one method or none, since more may come at run time.
  #
  # A run of calls that only prepare messages (see `SdmUml.Prepare`) is
  # ["prepare", the label of the step], whether or not the page shows
  # the methods.
  defp calls(links, by_id, numbers, beans, dispatches, builders) do
    ordered = SdmUml.Sequence.calls(links)

    env = %{
      ordered: ordered,
      by_id: by_id,
      numbers: numbers,
      dispatches: dispatches,
      builders: builders
    }

    for {from, _} <- ordered,
        Map.has_key?(numbers, from),
        match?(%{type: "method"}, by_id[from]),
        into: %{} do
      list =
        from
        |> visible_calls(env, [from])
        |> prepare_steps()
        |> Enum.uniq()
        |> Enum.flat_map(&call_json(&1, by_id, numbers, beans))

      {from, list}
    end
  end

  defp call_json({:alt, called, methods}, by_id, numbers, beans) do
    shown =
      for m <- methods,
          Map.has_key?(numbers, m.id),
          c <- call_json(m.id, by_id, numbers, beans),
          do: c

    [["alt", called_name(called, by_id), shown]]
  end

  defp call_json({:prepare, prepared}, _by_id, _numbers, _beans),
    do: [["prepare", SdmUml.Prepare.label(prepared)]]

  defp call_json({:state, kind, field, class}, _by_id, numbers, beans) do
    case numbers[class] do
      nil -> []
      n -> [with_bean([kind, field, n], n, beans)]
    end
  end

  defp call_json(to, by_id, numbers, beans) do
    class = class_number(by_id[to], numbers) || numbers[to]
    [with_bean([numbers[to], class], class, beans)]
  end

  defp with_bean(call, class, beans) do
    case beans[class] do
      nil -> call
      bean -> call ++ [bean]
    end
  end

  # For each shown class that a shown bean represents: the bean's number
  # (the lowest, if several represent it).
  defp beans(links, numbers) do
    for %{type: "represents", from: bean, to: class} <- links,
        b = numbers[bean],
        c = numbers[class],
        b != nil and c != nil,
        reduce: %{} do
      acc -> Map.update(acc, c, b, &min(&1, b))
    end
  end

  defp visible_calls(id, env, seen) do
    Enum.flat_map(Map.get(env.ordered, id, []), fn to ->
      target = env.by_id[to]

      cond do
        target == nil or to in seen ->
          []

        prepared = SdmUml.Prepare.step(target.key, env.builders) ->
          [{:prepare, [prepared]}]

        true ->
          visible_call(id, to, target, env, seen)
      end
    end)
  end

  defp visible_call(id, to, target, env, seen) do
    methods = Map.get(env.dispatches, {id, to})

    cond do
      "synthetic" in Map.get(target.attributes, "access", []) ->
        visible_calls(to, env, [to | seen])

      is_list(methods) ->
        [{:alt, target, methods}]

      Map.has_key?(env.numbers, to) ->
        [to]

      accessor = state_access(target) ->
        [accessor]

      true ->
        []
    end
  end

  # Joins each run of calls that prepare messages into one step.
  defp prepare_steps(calls) do
    calls
    |> Enum.reduce([], fn
      {:prepare, more}, [{:prepare, before} | acc] ->
        [{:prepare, SdmUml.Prepare.join(before, more)} | acc]

      call, acc ->
        [call | acc]
    end)
    |> Enum.reverse()
  end

  # The called method of a dispatched call with its class, such as
  # `Greeting.greet()`.
  defp called_name(called, by_id) do
    case by_id[called.parent] do
      %{type: "class", name: class} -> class <> "." <> called.name
      _ -> called.name
    end
  end

  # A plain getter or setter (the method attribute `property`) as an
  # access of its field.
  defp state_access(%{type: "method", parent: parent, attributes: %{"property" => p}})
       when is_binary(parent) do
    case p do
      %{"name" => field, "access" => "read"} when is_binary(field) ->
        {:state, "get", field, parent}

      %{"name" => field, "access" => "write"} when is_binary(field) ->
        {:state, "set", field, parent}

      _ ->
        nil
    end
  end

  defp state_access(_element), do: nil

  # The lifeline of a method is its class; anything else (such as a bean
  # that a call moved to in a view) is its own.
  defp class_number(%{type: "method", parent: parent}, numbers) when is_binary(parent),
    do: numbers[parent]

  defp class_number(_element, _numbers), do: nil

  # For each entry element (an HTTP endpoint, a scheduled job, …): the
  # methods that serve it, as [method number, number of the method's
  # class] and the bean that represents the class, if any.
  defp entries(elements, links, numbers, beans) do
    elements
    |> SdmUml.Sequence.entry_points(links)
    |> Enum.filter(
      &(Map.has_key?(numbers, &1.element.id) and Map.has_key?(numbers, &1.method.id))
    )
    |> Enum.group_by(& &1.element.id, fn e ->
      class = class_number(e.method, numbers) || numbers[e.method.id]
      with_bean([numbers[e.method.id], class], class, beans)
    end)
  end

  # What the element represents, or is represented by, in another view.
  # The structures that an estimate names similar to this one and that the
  # view shows, by element number: [number, value, field pairs].
  defp with_similar(json, similar, numbers) do
    case for(
           [other, value, pairs] <- similar,
           n = numbers[other],
           n != nil,
           do: [n, value, pairs]
         ) do
      [] -> json
      shown -> Map.put(json, "similar", shown)
    end
  end

  defp with_cross(json, []), do: json
  defp with_cross(json, refs), do: Map.put(json, "elsewhere", refs)

  # A method says how the code reads it (`label`, if more than its name)
  # and names the file of its data structure, if it has one.
  defp with_signature(json, %SdmSdk.Element{type: "method"} = e, structures) do
    label = SdmUml.Signature.label(e)
    json = if label != e.name, do: Map.put(json, "label", label), else: json

    case structures[e.id] do
      {hash, _, _} -> Map.put(json, "structure", hash)
      nil -> json
    end
  end

  defp with_signature(json, _element, _structures), do: json

  defp with_entries(json, []), do: json
  defp with_entries(json, entries), do: Map.put(json, "entry", entries)

  # A method with calls also names its class, the first lifeline of its
  # sequence diagram.
  defp with_calls(json, [], _class), do: json

  defp with_calls(json, calls, class),
    do: json |> Map.put("calls", calls) |> Map.put("class", class)

  defp diagram(%Box{} = box, ctx) do
    elements = elements(box.children ++ cards(box), ctx)
    # The cards of the events of lines (see `SdmUml.Layout.Path`) follow
    # the children; a line names its card by its place in "boxes".
    cards = cards(box)
    first_card = length(box.children)

    {paths, _} =
      Enum.map_reduce(box.paths, first_card, fn
        %Path{card: nil} = p, n -> {path_json(p, ctx.hashes), n}
        p, n -> {path_json(p, ctx.hashes) ++ [card_json(p.card, n)], n + 1}
      end)

    %{
      "boxes" => Enum.map(box.children ++ cards, &box_json(&1, ctx)),
      "paths" => paths,
      "relations" => Enum.map(box.relations, &relation_json(&1, ctx.hashes)),
      "mermaid" => Map.get(ctx.mermaid, box.id),
      "elements" => elements,
      "children_mermaid" => leaf_mermaid(box.children, ctx)
    }
    |> with_names(names(box.children, elements, ctx))
  end

  # The names of the elements that the flows of the behaviours in these
  # boxes name (the methods they call and their beans or classes) and that
  # the file does not hold already, by element number, so that the page
  # draws the flows without the search index.
  defp names(boxes, elements, ctx) do
    for %Box{behaviours: %{items: items}} = b <- boxes,
        id <- Enum.map(items, & &1.element) ++ serving(b, ctx),
        e = elements[Integer.to_string(ctx.numbers[id] || -1)],
        e != nil,
        call <- flat_calls(Map.get(e, "calls", [])) ++ Map.get(e, "entry", []),
        n <- call,
        is_integer(n),
        not Map.has_key?(elements, Integer.to_string(n)),
        into: %{} do
      # A method as the code reads it, as the flows label it.
      {Integer.to_string(n), SdmUml.Signature.label(ctx.by_id[ctx.ids[n]])}
    end
  end

  @flow_inline_depth 4

  # Calls with the alternatives of dispatched calls in their place.
  defp flat_calls(calls),
    do:
      Enum.flat_map(calls, fn
        ["alt", _name, alternatives] -> alternatives
        call -> [call]
      end)

  # The methods whose calls the flows of a bean's behaviours need: the
  # bean's own helpers (methods that are not behaviours) that its
  # behaviours call, a few calls deep, as the page follows them
  # (FLOW_INLINE_DEPTH in uml.js).
  defp serving(%Box{behaviours: nil}, _ctx), do: []

  defp serving(%Box{behaviours: bs} = b, ctx) do
    own = b.element && ctx.numbers[b.element]
    items = MapSet.new(bs.items, & &1.element)
    first = Enum.map(bs.items, & &1.element)
    helpers(first, own, items, ctx, @flow_inline_depth, MapSet.new(first))
  end

  defp helpers(_ids, _own, _items, _ctx, 0, _seen), do: []

  defp helpers(ids, own, items, ctx, depth, seen) do
    next =
      for id <- ids,
          [n, _class, ^own] <- flat_calls(Map.get(ctx.calls, id, [])),
          is_integer(n),
          callee = ctx.ids[n],
          not MapSet.member?(items, callee),
          not MapSet.member?(seen, callee),
          uniq: true,
          do: callee

    case next do
      [] -> []
      _ -> next ++ helpers(next, own, items, ctx, depth - 1, MapSet.union(seen, MapSet.new(next)))
    end
  end

  defp with_names(json, names) when names == %{}, do: json
  defp with_names(json, names), do: Map.put(json, "names", names)

  # Mermaid text of class-like boxes without an inner diagram of their own.
  defp leaf_mermaid(boxes, ctx) do
    for %Box{inner: nil, id: id} <- boxes, text = ctx.mermaid[id], text != nil, into: %{} do
      {ctx.hashes[id], text}
    end
  end

  defp box_json(%Box{} = b, ctx) do
    %{
      "h" => ctx.hashes[b.id],
      "kind" => Atom.to_string(b.kind),
      "element" => b.element && ctx.numbers[b.element],
      "rect" => [b.x, b.y, b.w, b.h],
      "lines" => Enum.map(b.lines, &line_json(&1, ctx.numbers)),
      "separators" => b.separators,
      "inner" => b.inner && [b.inner.x, b.inner.y, b.inner.w, b.inner.h, b.inner.scale],
      "layers" => b.layers
    }
    |> with_ports(b.ports, ctx)
    |> with_feeds(b.feeds, ctx)
    |> with_flows(MapSet.member?(ctx.flow_boxes, b.id))
    |> with_levels(b, ctx)
    |> with_cards(b, ctx)
    |> with_behaviours(b, ctx)
  end

  # The lines from the inner ports of a part to its beans, or from the
  # ports of a bean to the contracts beside it (see `SdmUml.Layout.Box`),
  # in the units of the part's inner diagram or of the bean, each as
  # [kind, back (1 for a response), element number of the bean or the
  # contract, [x, y, ...]] from the port on, and in a part [x, y] at the
  # end where the line meets the bean's ball or socket once that shows.
  # A line from the end of a line between parts has that end (or null)
  # and then a 1. Other boxes leave the key out.
  defp with_feeds(json, [], _ctx), do: json

  defp with_feeds(json, feeds, ctx) do
    Map.put(
      json,
      "feeds",
      for f <- feeds do
        [
          Atom.to_string(f.kind),
          if(f.back, do: 1, else: 0),
          ctx.numbers[f.element],
          Enum.flat_map(f.points, &Tuple.to_list/1)
        ] ++
          cond do
            Map.get(f, :line) -> [f.glyph && Tuple.to_list(f.glyph), 1]
            f.glyph -> [Tuple.to_list(f.glyph)]
            true -> []
          end
      end
    )
  end

  # The cards beside a selected box of a data structure with estimates
  # (see `SdmWebmap.Similar.cards/1`), one per level, as [title, [[text,
  # style], ...]]. Other boxes leave the key out.
  defp with_cards(json, %Box{levels: [_ | _], level: "fields", element: id}, ctx)
       when is_map_key(ctx.cards, id) do
    Map.put(
      json,
      "cards",
      for(c <- ctx.cards[id], do: [c.title, for({text, style} <- c.lines, do: [text, style])])
    )
  end

  defp with_cards(json, _box, _ctx), do: json

  # A bean whose behaviours have activities says so: they are in
  # `f/<box>.js`, which the page loads when it draws them.
  defp with_flows(json, false), do: json
  defp with_flows(json, true), do: Map.put(json, "flows", 1)

  # The state compartment and the behaviours of a bean (see
  # `SdmUml.Layout.Box`): "state" is [y, height]; "behaviours" has the
  # frame round many of them ([x, y, w, h, title line]) or null, where
  # their units lie in the box ([x, y, scale]), and each one as [x, y, w,
  # h, first name line, kind, further name lines, ports]. Other boxes
  # leave the keys out.
  defp with_behaviours(json, %Box{} = b, ctx) do
    json
    |> with_state(b.state)
    |> with_behaviour_boxes(b.behaviours, ctx)
    |> with_regions(b, ctx.numbers)
  end

  defp with_state(json, nil), do: json
  defp with_state(json, state), do: Map.put(json, "state", [state.y, state.h])

  defp with_behaviour_boxes(json, nil, _ctx), do: json

  defp with_behaviour_boxes(json, bs, ctx) do
    frame = bs.frame

    json
    |> Map.put("behaviours", %{
      "frame" => frame && [frame.x, frame.y, frame.w, frame.h, line_json(frame.title, %{})],
      "inner" => [bs.inner.x, bs.inner.y, bs.inner.scale],
      "items" =>
        Enum.map(
          bs.items,
          &[
            &1.x,
            &1.y,
            &1.w,
            &1.h,
            line_json(&1.line, ctx.numbers),
            Atom.to_string(&1.kind),
            Enum.map(&1.continued, fn l -> line_json(l, ctx.numbers) end),
            ports_json(Map.get(&1, :ports))
          ]
        )
    })
  end

  # The regions beside a bean (see `SdmUml.Layout.Box`): "frame" is [x, w]
  # of the bean between them; "regions" has "left" and "right", each
  # [x, y, w, h, title, contracts] or null, a contract as [x, y, w, h,
  # element number, name, technology, shape, category, start, deep, the
  # indexes of the behaviours that use it, back (1 for a response that
  # goes back to the caller), fields].
  defp with_regions(json, %Box{regions: nil}, _numbers), do: json

  defp with_regions(json, %Box{regions: regions, frame: frame}, numbers) do
    region = fn
      nil ->
        nil

      r ->
        [
          r.x,
          r.y,
          r.w,
          r.h,
          r.title,
          for c <- r.items do
            [
              c.x,
              c.y,
              c.w,
              c.h,
              numbers[c.element],
              c.name,
              c.technology,
              c.shape,
              c.category,
              if(c.start, do: 1, else: 0),
              if(c.deep, do: 1, else: 0),
              c.users,
              if(c.back, do: 1, else: 0),
              c.fields
            ]
          end
        ]
    end

    json
    |> Map.put("frame", [frame.x, frame.w])
    |> Map.put("regions", %{"left" => region.(regions.left), "right" => region.(regions.right)})
  end

  # The ports of a behaviour: [side, index of the contract in its region,
  # y] each, "in" on the left, "out" on the right, and a fourth field 1 if
  # the contract's line runs over the bus of that side into one shared
  # port.
  defp ports_json(nil), do: []

  defp ports_json(ports) do
    for {side, list} <- [{"in", ports.in}, {"out", ports.out}],
        p <- list,
        do: if(p.bus, do: [side, p.index, p.y, 1], else: [side, p.index, p.y])
  end

  # The lower levels of a box, which the page may show in its place: the
  # file of each one's inner diagram, its name, how many lines of the box's
  # header it keeps, and where its diagram lies. Other boxes leave the key
  # out.
  defp with_levels(json, %Box{levels: []}, _ctx), do: json

  defp with_levels(json, %Box{} = b, ctx) do
    json
    |> Map.put("level", b.level)
    |> Map.put(
      "levels",
      for l <- b.levels do
        %{
          "h" => ctx.hashes[l.id],
          "name" => l.name,
          "head" => length(l.lines),
          "inner" => [l.inner.x, l.inner.y, l.inner.w, l.inner.h, l.inner.scale]
        }
      end
    )
  end

  # Root components have ports, and their parts where delegations end
  # (`inner`, without a label); other boxes leave the key out.
  defp with_ports(json, [], _ctx), do: json

  defp with_ports(json, ports, ctx) do
    Map.put(
      json,
      "ports",
      for p <- ports do
        %{
          "kind" => Atom.to_string(p.kind),
          "h" => ctx.hashes[p.node],
          "at" => [p.x, p.y],
          "circle" => [p.cx, p.cy, p.r],
          "layers" => p.layers
        }
        |> put_if("label", p.label, p.label && line_json(p.label, ctx.numbers))
        |> put_if("secondary", p.secondary, 1)
        |> put_if("inner", p.inner, 1)
        |> put_if("bean", p.bean, 1)
        |> put_if("note", p.note, p.note && line_json(p.note, ctx.numbers))
        |> put_if("card", p.card, p.card && [p.card.x, p.card.y, p.card.w, p.card.h])
        |> put_if("share", p.share, p.share && line_json(p.share, ctx.numbers))
        |> put_if("scale", p.scale != 1, p.scale)
      end
    )
  end

  defp line_json(%Line{} = l, numbers),
    do: [
      l.x,
      l.y,
      l.width,
      l.text,
      Atom.to_string(l.style),
      l.full,
      l.element && numbers[l.element]
    ]

  # A secondary delegation (see `SdmUml.Layout.Path`) has a 1 at the end.
  # A line between parts with zoom levels has a 0 there, then its levels
  # `[first, last]`, 1 if it is `single`, and its `split` if it has one;
  # a line with the card of its event then has that card (see
  # `card_json/2`). Any other line with a card has a 2, three nulls and
  # the card.
  defp path_json(%Path{} = p, hashes) do
    [
      hashes[p.from],
      hashes[p.to],
      Atom.to_string(p.kind),
      if(p.heuristic, do: 1, else: 0),
      Enum.flat_map(p.points, &Tuple.to_list/1),
      p.label && line_json(p.label, %{})
    ] ++ path_tail(p)
  end

  defp path_tail(%Path{levels: {_, _} = levels} = p) do
    split = p.split && Tuple.to_list(p.split)

    [0, Tuple.to_list(levels), if(p.single, do: 1, else: 0)] ++
      if(p.card || split, do: [split], else: [])
  end

  defp path_tail(%Path{secondary: true}), do: [1]
  # Any other line with the card of its event.
  defp path_tail(%Path{card: %{}}), do: [2, nil, nil, nil]
  defp path_tail(_path), do: []

  # The card of a line's event: [x, y, w, h, scale, its place in the
  # diagram's "boxes"].
  defp card_json(%{x: x, y: y, w: w, h: h, scale: scale}, n), do: [x, y, w, h, scale, n]

  defp put_if(map, _key, falsy, _value) when falsy in [nil, false], do: map
  defp put_if(map, key, _truthy, value), do: Map.put(map, key, value)

  # An edge of a diagram laid out as a grid, drawn only for a selected box.
  defp relation_json(%Path{} = p, hashes),
    do: [hashes[p.from], hashes[p.to], Atom.to_string(p.kind), if(p.heuristic, do: 1, else: 0)]

  # Details and links of the elements of these boxes, of their member
  # lines and of the contracts beside them, by element number, and of the
  # helpers that the flows of their behaviours follow.
  defp elements(boxes, ctx) do
    ids =
      Enum.flat_map(boxes, fn b ->
        if(b.element, do: [b.element], else: []) ++
          for(%Line{element: e} <- member_lines(b), e != nil, do: e) ++
          region_elements(b) ++ serving(b, ctx)
      end)

    for id <- ids, n = ctx.numbers[id], n != nil, into: %{} do
      {Integer.to_string(n), element_json(id, n, ctx)}
    end
  end

  defp element_json(id, n, ctx) do
    e = ctx.by_id[id]

    %{
      "type" => e.type,
      "name" => e.name,
      "key" => e.key,
      "layers" => e.layers,
      "attributes" => Map.take(e.attributes, ctx.shown),
      "links" => Map.get(ctx.links, n, [])
    }
    |> with_calls(Map.get(ctx.calls, id, []), class_number(e, ctx.numbers))
    |> with_signature(e, ctx.structures)
    |> with_entries(Map.get(ctx.entries, id, []))
    |> with_cross(Map.get(ctx.cross, id, []))
    |> with_similar(Map.get(ctx.similar, id, []), ctx.numbers)
  end

  # For each class or data type that the structure of a method or of a
  # data type shows (other than at its top), the ids of those methods and
  # data types, sorted.
  defp used_in(numbers, by_id, resolve, structures) do
    of_methods = for {method, {_, _, ids}} <- structures, id <- ids, do: {id, method}

    of_types =
      for {id, _} <- numbers,
          %SdmSdk.Element{type: "data_type"} = e <- [by_id[id]],
          s = SdmUml.Structure.of(e, resolve),
          s != nil,
          node <- s.nodes,
          node.element != nil and node.element != id,
          do: {node.element, id}

    (of_methods ++ of_types)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, users} -> {id, users |> Enum.uniq() |> Enum.sort()} end)
  end

  # The numbers of the elements that have a file of their data flow
  # (`uml/e/<number>.js`), sorted.
  defp element_numbers(lineage, used_in, numbers) do
    (Map.keys(lineage) ++ Map.keys(used_in))
    |> Enum.map(&numbers[&1])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The file of an element's data flow: the element itself (the page may
  # not have loaded the diagram that holds it), its producers and
  # consumers (see `SdmWebmap.Lineage`) as `[link, entry, chain]`, and the
  # structures it is used in. Each element named is `[number, label]`,
  # the number `nil` for one the output does not show.
  defp element_flow(id, flow, used_in, ctx) do
    ref = fn other -> [ctx.numbers[other], label_of(ctx.by_id[other])] end
    item = fn i -> [i.link, i.entry && ref.(i.entry), Enum.map(i.chain, ref)] end
    flow = flow || %{produced: [], consumed: [], truncated: false}

    %{
      "element" => element_json(id, ctx.numbers[id], ctx),
      "produced" => Enum.map(flow.produced, item),
      "consumed" => Enum.map(flow.consumed, item),
      "truncated" => flow.truncated,
      "used_in" => Enum.map(used_in, ref)
    }
  end

  defp label_of(nil), do: "…"
  defp label_of(%SdmSdk.Element{} = e), do: SdmUml.Signature.label(e)

  # The levels that the boxes of the view have, by the name of their own
  # level (such as spring): that name, then the names below it, in order,
  # so that the page can offer to show one level in all of them.
  defp level_names(boxes) do
    for {%Box{levels: [_ | _]} = b, _} <- boxes do
      {b.level, [b.level | Enum.map(b.levels, & &1.name)]}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {own, lists} -> {own, lists |> Enum.sort() |> Enum.concat() |> Enum.uniq()} end)
  end

  # For the file of each level: the name of its box and of the level, as
  # in "OwnerService (java)", to say where a search hit lies.
  defp level_places(boxes, hashes) do
    for {%Box{levels: [_ | _]} = b, _} <- boxes, l <- b.levels, into: %{} do
      name = Enum.find(b.lines, &(&1.style in [:name, :abstract_name]))
      {hashes[l.id], "#{name && (name.full || name.text)} (#{l.name})"}
    end
  end

  # The shown elements in number order: [name, type, key, path, member?],
  # with each distinct path of box files listed once, and for paths through
  # a lower level of a box, where they lie (the innermost level).
  defp search(by_id, numbers, locations, places) do
    entries = numbers |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
    paths = entries |> Enum.map(&elem(locations[&1], 0)) |> Enum.uniq()
    path_index = paths |> Enum.with_index() |> Map.new()

    where =
      for {path, i} <- Enum.with_index(paths),
          place = path |> Enum.reverse() |> Enum.find_value(&places[&1]),
          place != nil,
          into: %{},
          do: {Integer.to_string(i), place}

    %{
      "paths" => paths,
      "where" => where,
      "entries" =>
        for id <- entries do
          e = by_id[id]
          {path, member} = locations[id]
          [e.name, e.type, e.key, path_index[path], member]
        end
    }
  end
end
