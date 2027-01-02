# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Uml do
  @moduledoc """
  The files of the UML view: the map's nested UML diagrams, laid out by
  `SdmapUml.Layout`, split into one file per diagram so that the page loads
  only what is on screen.

    * `uml/map.js`: the map's name, sources, the root boxes and the text
      metrics of the layout
    * `uml/d/<box>.js`: the inner diagram of one box: its boxes (without
      their own inner diagrams), the edges between them, the details and
      links of the elements shown in it, and its Mermaid text
    * `uml/search.js`: the name, type, key and location of every element
      shown, loaded when the search or a link is first used; the parts of
      generated code (the nested classes and members of a class that a
      setup component of kind `descriptors` stands for) are `unlisted`:
      links lead to them, the search does not list them; `roots` names the
      roots, to tell elements apart that several of them have
    * `uml/f/<box>.js`: the activities of the behaviours of a bean and of
      the helpers they reach (see `SdmapWebmap.Activity`), loaded when the
      page draws one of them, with the data structures of the messages
      they name by key, each as its number, and what several nodes have
      behind them once (see `SdmapWebmap.Activity.Shared`), if any
    * `uml/s/<n>.js`: data structures: of methods that take
      or give classes of the map (`SdmapUml.Structure`), of tables' data
      models (`SdmapUml.DataModel`) and of what contracts carry, and
      `uml/k/<n>.js`: the classes in them, loaded when the page draws one,
      with `uml/refs.js` and `uml/used.js`: how they refer to each other and
      where they are used (see `SdmapWebmap.Structures`)

  The page shows the map's augmented view (see `SdmapUml.View`): all layers,
  and every element that represents code (such as a Spring bean) in place
  of the code it stands for. Whatever the configuration's views are, the
  page shows this one. An element that a representer stands for (such as
  the class of a bean and its methods) is located at its representer, so
  that the search and links lead there, and its links are those of the
  full map.

  Each file is a script that hands its data to a function of the page
  (`SDMAP_UML.map`, `SDMAP_UML.diagram`, `SDMAP_UML.search`, `SDMAP_UML.flows`), because pages
  opened from disk may load scripts but not fetch files. A box's file is
  named after a digest of the box's id, so names are stable and safe.

  Elements are referred to by their number, which comes from the id alone
  (see `SdmapWebmap.Numbers`): the search index lists the shown elements by
  name and id, and the number of each beside them. An element's
  location is the list of box files from a root down to the box that shows
  it, and whether it is a member line of that box (a field, method,
  column, key, endpoint or job) rather than the box itself.
  """

  alias SdmapLifecycle.Report
  alias SdmapReach.{CallTargets, Concurrent, MethodRun, Order, Surely, Transaction, Words}
  alias SdmapSdk.Parallel
  alias SdmapSpec.CanonicalJson
  alias SdmapUml.{Frames, Layout}
  alias SdmapUml.Layout.{Arranged, Box, Line, Path}
  alias SdmapWebmap.{Activity, AtEnd, Numbers, Structures}
  alias SdmapWebmap.Activity.{EffectSets, Kept, Known, Shared}

  # The steps of preparing the files, for the progress of the output;
  # making the files then reports one per file.
  @steps 7
  @map_file "uml/map.js"

  # For about how many elements there is a file of data structures.
  @elements_for_file 512

  @doc "The files of the UML view, as `{path, iodata}` pairs."
  @spec files(SdmapSdk.Output.Input.t()) :: [{String.t(), iodata()}]
  def files(input),
    do:
      input |> made(nil, fn _records, _last, _digests, _arranged -> fn -> nil end end) |> elem(0)

  @doc """
  The files of the UML view, and what to keep for the next rendering of a map, which takes
  from it what is still the same: `last` is what the last rendering gave, or `nil`.
  """
  @spec files_after(SdmapSdk.Output.Input.t(), binary() | nil) ::
          {[{String.t(), iodata()}], binary()}
  def files_after(input, last) do
    # This process holds `last` and its text, which is several times as long. Without room
    # for them, the few binaries that it makes each lead to a garbage collection that
    # frees nothing.
    room = Process.flag(:min_bin_vheap_size, byte_size(last || ""))

    try do
      made(input, last, fn records, last, digests, arranged ->
        texts = [records |> Kept.state(last, digests) |> Kept.encode(), Kept.encode(arranged)]
        beside(input.shared, fn -> Kept.packed(texts) end)
      end)
    after
      Process.flag(:min_bin_vheap_size, room)
    end
  end

  defp made(input, last, keep) do
    targets = input.call_targets || CallTargets.find(input.elements, input.links)
    # What runs for the elements of a chain is drawn within its loop.
    settled = &Surely.settled(CallTargets.conditional(targets), &1)
    input = %{input | links: Enum.map(input.links, settled)}

    {elements, links, shadows} =
      SdmapUml.View.project_with_shadows(input.elements, input.links, augmented(input))

    # Unpacked and packed while others work: neither needs anything of them.
    last = beside(input.shared, fn -> Kept.unpacked(last) end)

    view_files(%{input | elements: elements, links: links}, {last, keep}, %{
      shadows: shadows,
      similar: similar(input.inferences),
      full: {input.elements, input.links, targets}
    })
  end

  @doc """
  `uml/map.js`, the only file that names the snapshots of the sources, with
  those of `sources`; `read` gives its last content.
  """
  @spec update_sources([map()], (String.t() -> {:ok, binary()} | :error)) ::
          {:ok, [{String.t(), iodata()}]} | :render
  def update_sources(sources, read) do
    with {:ok, "SDMAP_UML.map(" <> call} <- read.(@map_file),
         {:ok, %{} = map} <- call |> String.trim_trailing(");\n") |> JSON.decode() do
      map = %{map | "sources" => Enum.map(sources, &source/1)}
      {:ok, [{@map_file, script("map", [map])}]}
    else
      _ -> :render
    end
  end

  # The augmented view: all layers, and all representing elements in
  # place of what they represent.
  defp augmented(input) do
    layers = input.elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
    representing = for %{type: "represents", from: f} <- input.links, into: MapSet.new(), do: f

    abstractions =
      input.elements
      |> Enum.filter(&MapSet.member?(representing, &1.id))
      |> Enum.flat_map(& &1.layers)
      |> Enum.uniq()
      |> Enum.sort()

    %{name: "augmented", layers: layers, abstractions: abstractions}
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

  # For each kind of nodes and relationships of a graph: the relationships
  # it is part of, as [from, relationship, to], each an element number, or
  # the label of nodes that the map does not have.
  defp joins(elements, numbers) do
    number = fn
      nil -> nil
      {label, id} -> numbers[id] || label
    end

    for {r, from, to} <- SdmapUml.DataModel.ends(elements),
        numbers[r] != nil,
        id <- Enum.uniq([r | for({_, id} when id != nil <- [from, to], do: id)]) do
      {id, [number.(from), numbers[r], number.(to)]}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp view_files(input, {last, keep}, others) do
    {full_elements, full_links, targets} = others.full
    step = &input.progress.(&1, @steps, "steps")
    step.(0)

    # The data flows need nothing of the diagrams.
    lineage =
      beside(input.shared, fn ->
        SdmapWebmap.Lineage.flows(full_elements, full_links, targets)
      end)

    in_view = Map.new(input.elements, &{&1.id, &1})
    # Elements that a representer stands for (such as the class of a bean)
    # are not in the view, but in the full map.
    by_id = full_elements |> Map.new(&{&1.id, &1}) |> Map.merge(in_view)

    # What the calls run and the methods do; the diagrams wait for it.
    code = beside(input.shared, fn -> code(by_id, others.full) end)

    # Nor do the structures: which of them are shown is known later.
    structures =
      beside(input.shared, fn ->
        env = structure_env(by_id, full_elements, full_links, input.shared)
        keys = for(e <- input.elements, key <- structure_keys(e), do: key)
        {env, made_structures(keys, env, input.shared)}
      end)

    context = SdmapUml.Build.context(full_elements, full_links)
    requests = SdmapUml.Requests.index(Map.values(by_id), full_links)
    dispatches = SdmapUml.Sequence.dispatches(full_elements, full_links, targets)
    code = code.()
    uses = Map.put(code.uses, :interceptors, code.aspects)
    roots = SdmapUml.diagrams(input.elements, input.links, {context, uses})

    [last, arranged] = last.()

    {layout, arranged} =
      Arranged.keeping(Kept.arranged(arranged), fn -> Layout.layout(roots) end, input.shared)

    mermaid = roots |> SdmapUml.mermaid() |> Map.new(&{&1.node, &1.text})
    step.(1)

    boxes = Enum.flat_map(layout.boxes, &walk(&1, []))
    hashes = hashes(boxes)

    locations =
      boxes |> locations(hashes) |> at_representers(others.shadows, by_id) |> at_types(by_id)

    # The elements shown in the order of their names, and the number of each.
    shown =
      by_id
      |> Map.values()
      |> Enum.filter(&Map.has_key?(locations, &1.id))
      |> Enum.sort_by(&{&1.name, &1.id})
      |> Enum.map(& &1.id)

    numbers = Numbers.of(shown)
    ids = Map.new(numbers, fn {id, n} -> {n, id} end)
    # The layout takes several times the memory of what it gives.
    :erlang.garbage_collect()

    step.(2)

    # Their links are those of the full map.
    shadowed = for {id, _} <- numbers, not Map.has_key?(in_view, id), into: MapSet.new(), do: id

    shadowed_links =
      for l <- full_links,
          MapSet.member?(shadowed, l.from) or MapSet.member?(shadowed, l.to),
          do: l

    links =
      beside(input.shared, fn ->
        places = shown |> Enum.with_index() |> Map.new(fn {id, place} -> {numbers[id], place} end)
        same = SdmapUml.Build.same_operations(full_elements)
        lists = links(input.links ++ shadowed_links, numbers, places, same)

        # Encoded, they take a fraction of the memory in each process with a copy of them.
        {Map.new(lists, fn {n, list} -> {n, :erlang.term_to_binary(list)} end),
         Activity.resources_of(lists, &by_id[ids[&1]])}
      end)

    beans = beans(full_links, numbers, by_id)
    builders = SdmapUml.Prepare.builders(full_elements)
    {env, ready} = structures.()
    env = %{env | numbers: numbers}

    structures =
      shown |> structure_keys(boxes, by_id) |> structures([], ready, env, input.shared)

    structure_numbers = structure_numbers(structures, shown)
    used = Structures.used(structures, env)
    step.(3)

    %{dispatch: dispatch, variants: variants, aspects: aspects, proceeds: proceeds} = code

    lineage = lineage.()
    lifecycle = lifecycle(numbers, by_id, full_links)

    {calls, calls_on, ends} =
      calls(
        full_links,
        by_id,
        numbers,
        beans,
        {dispatches, dispatch, variants},
        {builders, requests},
        {aspects, proceeds, code.effects, structure_numbers},
        input.shared
      )

    step.(4)

    {links, resources} = links.()

    ctx = %{
      hashes: hashes,
      by_id: by_id,
      numbers: numbers,
      links: links,
      resources: resources,
      mermaid: mermaid,
      ids: ids,
      labels: labels(shown, by_id),
      calls: calls,
      calls_on: calls_on,
      ends: ends,
      leading: leading(calls, calls_on, full_links, numbers, by_id),
      dispatch: dispatch,
      effects: code.effects,
      variants: variants,
      entries: entries(full_elements, full_links, numbers, beans),
      similar: others.similar,
      joins: joins(full_elements, numbers),
      gaps: SdmapUml.Gaps.at_elements(full_elements, full_links),
      flow_boxes: MapSet.new(),
      class_flows: %{},
      builders: builders,
      structures: structure_numbers,
      aspects: aspects,
      proceeds: proceeds,
      beans: beans,
      provided: provided(aspects, locations),
      intercepting: intercepting(full_links, by_id, numbers, beans, calls),
      requests: requests,
      namesakes: env.namesakes
    }

    # Nor is what led to the context needed any more.
    :erlang.garbage_collect()

    {flows, classes, across, effects, kept} =
      Shared.keeping(&flows(boxes, ctx, beans, full_links, {input.shared, last}, &1))

    {records, last, digests} = kept
    state = keep.(records, last, digests, arranged)
    with_activities = for {file, _} <- classes, into: MapSet.new(), do: file

    ctx = %{
      ctx
      | flow_boxes: flows |> Enum.map(&elem(&1, 0)) |> MapSet.new(),
        class_flows:
          for(
            {class, file} <- class_files(ctx.by_id, full_links),
            MapSet.member?(with_activities, file),
            into: %{},
            do: {class, file}
          )
    }

    step.(5)

    map = %{
      "name" => input.name,
      "sources" => Enum.map(input.sources, &source/1),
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
      "elements" => elements(layout.boxes, ctx),
      "mermaid" => leaf_mermaid(layout.boxes, ctx),
      "element_files" => element_numbers([lineage, used.classes, lifecycle], numbers)
    }

    map = Map.merge(map, unread(full_elements))

    step.(6)

    structures =
      flows
      |> Enum.concat(classes)
      |> named_keys()
      |> structures(structures, %{}, env, input.shared)

    step.(7)

    structure_numbers = structure_numbers(structures, shown)

    {structure_files, class_numbers} =
      structure_files(structures, structure_numbers, used, env, input.shared)

    unlisted = unlisted(others.shadows, full_links, by_id)

    data = %{ctx: ctx, structures: structure_numbers}

    parts = %{
      map: map,
      search: search(by_id, shown, numbers, locations, unlisted),
      boxes: boxes,
      flows: flows,
      classes: classes,
      structures: structure_files,
      across: across,
      effects: effects,
      elements:
        for n <- map["element_files"] do
          id = ctx.ids[n]
          {n, id, lineage[id], used.classes[id] && class_numbers[id], Map.get(lifecycle, id, [])}
        end
    }

    lists = file_list(hashes, parts)
    # What only led to the files is no longer needed.
    :erlang.garbage_collect()
    {with_data(data, input.shared, &make_files(lists, &1, input.progress)), state.()}
  end

  # Each file as its path and what `content/2` makes it from, with what only
  # this file needs, so that not every process holds all of it, in the lists that a
  # process makes at once: the map, the search index and each diagram alone, the
  # largest first, so that no process still works on one when the others are done;
  # then sorted by path those of the activities, structures and elements.
  defp file_list(hashes, parts) do
    size = fn {%Box{children: children, paths: paths}, _chain} ->
      length(children) + length(paths)
    end

    diagrams =
      for {%Box{inner: inner} = box, _chain} <- Enum.sort_by(parts.boxes, size, :desc),
          inner != nil do
        hash = hashes[box.id]
        {"uml/d/#{hash}.js", {:diagram, hash, without_inner(box)}}
      end

    flows =
      for {id, activities} <- parts.flows,
          hash = hashes[id],
          do: {"uml/f/#{hash}.js", {:flows, hash, activities}}

    classes =
      for {"c-" <> hash = file, activities} <- parts.classes,
          do: {"uml/c/#{hash}.js", {:flows, file, activities}}

    structures =
      for {path, function, args} <- parts.structures, do: {path, {:made, function, args}}

    elements = for {n, _, _, _, _} = e <- parts.elements, do: {"uml/e/#{n}.js", {:element, e}}
    across = [{"uml/across.json", {:across, parts.across}} | parts.effects]

    map = {@map_file, {:made, "map", [parts.map]}}
    search = {"uml/search.js", {:made, "search", [parts.search]}}
    others = Enum.sort_by(flows ++ classes ++ structures ++ elements ++ across, &elem(&1, 0))
    Enum.map([map, search | diagrams], &[&1]) ++ Parallel.chunks(others)
  end

  # A box without what only the files of the boxes in it show: the process
  # that makes its file gets a copy of it.
  defp without_inner(%Box{} = box) do
    leaf = &%{&1 | children: [], paths: [], relations: []}

    paths =
      Enum.map(box.paths, fn
        %Path{card: nil} = p -> p
        p -> put_in(p.card.box, leaf.(p.card.box))
      end)

    %{box | children: Enum.map(box.children, leaf), paths: paths}
  end

  defp content({:diagram, hash, box}, data),
    do: script("diagram", [hash, diagram(box, data.ctx)])

  defp content({:flows, name, activities}, data) do
    {keys, written} = activities |> Enum.sort() |> Enum.unzip()
    {texts, lists} = Shared.file(written)

    activities =
      for {key, text} <- Enum.zip(keys, texts), do: [CanonicalJson.encode!(key), ":", text]

    shown =
      for %{named: named} <- written, {key, _} <- named, n = data.structures[key], into: %{} do
        {key, n}
      end

    args = [name, {:json, ["{", Enum.intersperse(activities, ","), "}"]}]

    case {shown, lists} do
      {none, []} when none == %{} -> script("flows", args)
      {_, []} -> script("flows", args ++ [shown])
      _ -> script("flows", args ++ [shown, {:json, ["[", Enum.intersperse(lists, ","), "]"]}])
    end
  end

  defp content({:made, function, args}, _data), do: script(function, args)
  defp content({:across, contracts}, _data), do: CanonicalJson.encode!(contracts)

  defp content({:element, {n, id, flow, class, lifecycle}}, %{ctx: ctx}) do
    flow = element_flow(id, flow, class, ctx)
    lifecycle = for s <- lifecycle, do: section_json(s, ctx)
    script("element", [n, Map.put(flow, "lifecycle", lifecycle)])
  end

  # What the entries do to a dataset, or what an entry runs after, each line
  # as `[text, entry, notes, lines below, whether these are a group]`.
  defp section_json(section, ctx),
    do: [section.title, Enum.map(section.items, &item_json(&1, ctx)), section.note]

  defp item_json(item, ctx) do
    entry = item.entry && [ctx.numbers[item.entry.id], label_of(item.entry)]
    [item.text, entry, item.notes, Enum.map(item.items, &item_json(&1, ctx)), item.group]
  end

  defp lifecycle(numbers, by_id, links) do
    access = Report.access(by_id, links)

    for {id, _} <- numbers,
        sections = Report.sections(by_id[id], access),
        sections != [],
        into: %{},
        do: {id, sections}
  end

  # Makes the files of `file_list/2`, reporting the files done after each
  # list, in order.
  defp make_files(lists, map, progress) do
    total = lists |> Enum.map(&length/1) |> Enum.sum()
    progress.(0, total, "files")

    lists
    |> map.(fn files, data ->
      # As binaries, which go to this process without a copy.
      for {path, from} <- files, do: {path, IO.iodata_to_binary(content(from, data))}
    end)
    |> Enum.map_reduce(0, fn made, done ->
      done = done + length(made)
      progress.(done, total, "files")
      {made, done}
    end)
    |> elem(0)
    |> Enum.concat()
  end

  # The keys of the structures that the effects of activities name, sorted.
  defp named_keys(files) do
    Enum.sort(
      for {_, activities} <- files,
          {_, %{named: named}} <- activities,
          {key, _} <- named,
          uniq: true,
          do: key
    )
  end

  # The resolver of structures, with what each class and data type adds to
  # those that show it, and the ids of the classes that it refers to.
  defp resolver(elements, links, shared?) do
    resolve = SdmapUml.Structure.resolver(elements, links)

    representers = for %{type: "represents"} = l <- links, into: MapSet.new(), do: l.from

    parts =
      elements
      |> Enum.filter(&(&1.type in ["unit", "data_type"] or &1.id in representers))
      |> map_once(resolve, shared?, &{&1.id, SdmapUml.Structure.part(&1, &2)})
      |> Map.new()

    {SdmapUml.Structure.with_parts(resolve, parts), Structures.refs(parts)}
  end

  # What the calls of the map run, what intercepts them, what each method reads and
  # writes, and what the diagrams of components show of that (`uses`).
  defp code(by_id, {_elements, all, targets}) do
    {apart, elements, links, of} = CallTargets.apart(targets, Map.values(by_id), all)
    shown = by_id
    by_id = if of == %{}, do: by_id, else: Map.new(elements, &{&1.id, &1})
    facts = SdmapUml.Effects.facts(elements, links, by_id, apart)
    outside = Activity.outside(facts.leaving, links, by_id)
    used = SdmapUml.Build.own_uses(facts.leaving, links, by_id)
    [effects, uses] = SdmapUml.Effects.reached(facts, links, by_id, [outside, used])

    %{
      dispatch: CallTargets.index(targets, Map.values(shown)),
      variants: CallTargets.variants(targets, shown),
      aspects: Activity.Aspects.index(facts.interceptors, all, shown),
      proceeds: facts.proceeds,
      effects:
        outside
        |> Activity.effects(effects, with_given(all, links, of), by_id)
        |> Map.put(:given, given(links, of)),
      uses: uses
    }
  end

  # The links of the map with those of what methods do for the constants of a call, `of` which
  # methods they are (`CallTargets.apart/3`).
  defp with_given(all, _links, of) when of == %{}, do: all

  defp with_given(all, links, of),
    do: all ++ for(l <- links, is_map_key(of, l.from) or is_map_key(of, l.to), do: l)

  # What a method runs of another for the constants that it gives, if they are always the same.
  defp given(links, of) do
    for(%{type: "calls"} = l when is_map_key(of, l.to) <- links, do: {{l.from, of[l.to]}, l.to})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.filter(&match?({_, [_]}, &1))
    |> Map.new(fn {call, [id]} -> {call, id} end)
  end

  # What structures read, but for the numbers of the elements shown.
  defp structure_env(by_id, elements, links, shared?) do
    {resolve, refs} = resolver(elements, links, shared?)

    %{
      resolve: resolve,
      refs: refs,
      data_models: SdmapUml.DataModel.index(elements, links, resolve),
      by_id: by_id,
      numbers: %{},
      namesakes: namesakes(elements)
    }
  end

  # The key of the structure that an element may have of its own: the parameters of a
  # method, or the data model of a table.
  defp structure_keys(%{type: "function", id: id}), do: ["method:" <> id]
  defp structure_keys(%{type: "dataset", id: id}), do: ["table:" <> id]
  defp structure_keys(_element), do: []

  # The keys of the structures that boxes show: those that the contracts in
  # the regions of beans carry (see SdmapUml.Use), and those of the elements
  # `shown`, in their order.
  defp structure_keys(shown, boxes, by_id) do
    contracts =
      for {%Box{regions: %{} = regions}, _} <- boxes,
          region <- [regions.left, regions.right],
          region != nil,
          %{structure: key} <- region.items,
          is_binary(key),
          uniq: true,
          do: key

    Enum.sort(contracts) ++ Enum.flat_map(shown, &structure_keys(by_id[&1]))
  end

  # The structure that each of `keys` names, or nil.
  defp made_structures(keys, env, shared?),
    do: keys |> Enum.zip(map_once(keys, env, shared?, &Structures.diagram/2)) |> Map.new()

  # The structures `made` and behind them those of `keys` that name one, each
  # with its key; `ready` are some of `made_structures/3`.
  defp structures(keys, made, ready, env, shared?) do
    known = MapSet.new(made, &elem(&1, 0))
    keys = keys |> Enum.uniq() |> Enum.reject(&(&1 in known))
    more = keys |> Enum.reject(&is_map_key(ready, &1)) |> made_structures(env, shared?)
    found = Map.merge(ready, more)
    made ++ for key <- keys, s = found[key], do: {key, s}
  end

  # The number of each by its key. How many files they take comes from the
  # elements shown: activities add structures to those that have numbers by then
  # (see `structures/4`).
  defp structure_numbers(structures, shown) do
    range = shown |> length() |> div(@elements_for_file) |> Numbers.range()
    structures |> Enum.map(&elem(&1, 0)) |> Numbers.of(range)
  end

  defp structure_files(structures, numbers, used, env, shared?) do
    structures
    |> Enum.map(fn {key, structure} -> {numbers[key], structure} end)
    |> Structures.files(used, env, &map_once(&1, env, shared?, &2))
  end

  # Calls `fun` with a function that maps the chunks of a list with `data`:
  # on all schedulers if the input is shared, since a process then copies
  # what `data` adds but not the elements and links in it, which are nearly
  # all; else one after another in this process. The results come in order.
  defp with_data(data, true, fun), do: Parallel.with_workers(data, fun)

  defp with_data(data, false, fun),
    do: fun.(fn chunks, f -> Stream.map(chunks, &f.(&1, data)) end)

  # Starts `fun` beside this process if the input is shared; the function
  # returned waits for its result, else makes it.
  defp beside(true, fun) do
    task = Parallel.async(fun)
    fn -> Parallel.await(task) end
  end

  defp beside(false, fun), do: fun

  # `fun` of each item of `list` and `data` (see `with_data/3`).
  defp map_once(list, data, shared?, fun),
    do: with_data(data, shared?, &Parallel.map_with(list, &1, fun))

  # The file with the lists of effects that the activities have the keys of
  # (see `SdmapWebmap.Activity.EffectSets`): the effects, then each list's key
  # and its difference to another, by the places of the effects; and what lies
  # behind each contract that code requests or publishes to, by its number: the
  # methods that receive it, each as [its number or label, 2 if it is only
  # possible, when it runs if the sender does not wait, the place of the list of its
  # effects].
  defp effects_file(files, env) do
    digests = env.effects.digests

    behind =
      for {id, receivers} <- env.effects.behind,
          n = env.numbers[id],
          into: %{},
          do: {Integer.to_string(n), receivers}

    # A method that receives many contracts does the same for each.
    methods =
      for {_n, receivers} <- behind, {id, _, _} <- receivers, uniq: true, into: %{} do
        {id, Activity.all_effects(env.by_id[id], env)}
      end

    listed =
      for {_, activities} <- files,
          {_, %{listed: listed}} <- activities,
          list <- listed,
          into: %{},
          do: list

    of_methods =
      for {_id, [_ | _] = set} <- methods, into: %{}, do: {EffectSets.key(set, digests), set}

    [effects, keys, sets] = listed |> Map.merge(of_methods) |> lists(env)
    set = keys |> Enum.with_index() |> Map.new()

    methods =
      Map.new(methods, fn {id, effects} ->
        {id, {label(id, env), set[EffectSets.key(effects, digests)]}}
      end)

    behind = Map.new(behind, fn {n, of} -> {n, Enum.map(of, &received(&1, methods))} end)

    if keys == [] and behind == %{},
      do: [],
      else: [{"uml/effects.js", {:made, "effects", [effects, keys, sets, behind]}}]
  end

  defp received({id, later, possible}, methods) do
    {label, set} = methods[id]
    [label, if(possible, do: Activity.happens(:possible), else: 0), later, set]
  end

  defp label(id, env) do
    [n, _file, _key, label, _possible] = Activity.offer(env.by_id[id], false, env)
    n || label
  end

  defp lists(listed, env) do
    differences = EffectSets.differences(listed)

    numbers =
      for({_key, {_place, added, _removed}} <- differences, n <- added, do: n) |> Enum.uniq()

    numbers = Enum.sort(numbers)
    place = numbers |> Enum.with_index() |> Map.new()
    # What a structure holds is drawn, not listed.
    effects =
      for n <- numbers, do: n |> Activity.effect_json(env.effects.all, env.numbers) |> plain()

    sets =
      for {_key, {other, added, removed}} <- differences,
          do: [other, Enum.map(added, &place[&1]), Enum.map(removed, &place[&1])]

    [effects, Enum.map(differences, &elem(&1, 0)), sets]
  end

  defp plain([_, _, _, _, _, data | _] = effect) when data != nil,
    do: List.replace_at(effect, 5, nil)

  defp plain(effect), do: effect

  # The activities of the behaviours of each bean (see `SdmapWebmap.Activity`),
  # by the bean's box: those of their methods, by element number; also
  # those of the bean's
  # methods that are no behaviours but that code outside the bean calls.
  # Beans without any are left out. And the activities of the methods of
  # classes that are no beans that they reach, by the file of each class.
  defp flows(boxes, ctx, beans, full_links, {shared?, last}, kept) do
    behaviours =
      for {%Box{behaviours: %{items: items}}, _} <- boxes,
          item <- items,
          into: MapSet.new(),
          do: item.element

    implementations = ctx.dispatch.implementations
    called = called_from_outside(full_links, ctx, beans, behaviours, implementations)

    by_key =
      ctx.by_id
      |> Map.values()
      |> Enum.filter(&(&1.type in ["unit", "function"]))
      |> Enum.sort_by(& &1.id)
      |> Map.new(&{&1.key, &1})

    env = %{
      by_key: by_key,
      by_id: ctx.by_id,
      fields: Activity.fields(by_key),
      numbers: ctx.numbers,
      ids: ctx.ids,
      beans: beans,
      behaviours: behaviours,
      roots: roots(ctx.by_id),
      calls: ctx.calls,
      resources: ctx.resources,
      builders: ctx.builders,
      files: activity_files(boxes, ctx, called),
      classes: Map.merge(class_files(ctx.by_id, full_links), provided_files(ctx)),
      calling: calling(full_links, ctx.by_id),
      handed: handed(full_links),
      implementations: implementations,
      dispatch: ctx.dispatch,
      variants:
        Map.new(ctx.variants, fn {id, classes} -> {id, Map.new(classes, &{&1.id, &1})} end),
      effects: ctx.effects,
      offered: Activity.offered(full_links, ctx.by_id),
      aspects: ctx.aspects,
      requests: ctx.requests,
      ends: ctx.ends,
      anonymous: Activity.anonymous_classes(by_key),
      namesakes: ctx.namesakes
    }

    with_activities =
      for {%Box{} = box, _} <- boxes,
          own = box.element && ctx.numbers[box.element],
          items = behaviour_items(box),
          extra = Map.get(called, own, []),
          items != [] or extra != [] do
        {box.id, items, extra, own}
      end

    tables = Known.tables(env)
    last = last |> Kept.decode() |> Kept.ready(tables)
    asking = %{tables: tables, kept: kept}

    with_data(asking, shared?, fn map ->
      {found, classes} = kept(with_activities, own_flows(env), asking, last, map)
      records = Enum.concat([classes | Enum.map(found, &elem(&1, 1))])
      found = for {id, kept} <- found, placed = Kept.placed(kept), placed != %{}, do: {id, placed}

      classes =
        for {{file, key}, activity} <- Kept.placed(classes), reduce: %{} do
          files -> Map.update(files, file, %{key => activity}, &Map.put(&1, key, activity))
        end

      provided =
        for {id, file} <- provided_files(ctx),
            do:
              {file,
               %{
                 Integer.to_string(ctx.numbers[id]) =>
                   Shared.written(Activity.provided(id, asking), kept)
               }}

      classes = Enum.sort(Enum.to_list(classes) ++ provided)
      effects = effects_file(found ++ classes, env)
      {found, classes, across(env), effects, {records, last, tables.digests}}
    end)
  end

  # The activities of the beans, by box, then those of the classes that they and `flows`
  # reach: each made, or taken from `last` if it would be the same.
  defp kept(beans, flows, asking, last, map) do
    valid = Kept.valid(last, map)
    of_beans = Enum.group_by(valid, fn {{_id, own, in_class?}, _} -> {own, in_class?} end)

    found =
      for {id, items, extra, own} <- beans do
        {id, items, extra, own, Map.new(Map.get(of_beans, {own, false}, []))}
      end
      |> Parallel.map_with(map, fn {id, items, extra, own, valid}, env ->
        {id, activities(items, extra, own, Map.put(env, :valid, valid))}
      end)

    classes =
      found
      |> Enum.flat_map(fn {_id, {_kept, outside}} -> outside end)
      |> Enum.concat(flows)
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.id)
      |> Activity.classes(asking, &classes(&1, &2, valid, map))

    {for({id, {kept, _}} <- found, do: {id, Kept.completed(kept, last)}),
     Kept.completed(classes, last)}
  end

  # Each process gets of `valid` only what it needs.
  defp classes(methods, fun, valid, map) do
    methods
    |> Enum.map(&{&1, Map.take(valid, [{&1.id, nil, true}])})
    |> Parallel.map_with(map, fn {m, valid}, env -> fun.(m, Map.put(env, :valid, valid)) end)
  end

  # The contracts of calls and messages that the map shows, by id: each
  # with its number and the code in the map that offers it (see
  # `SdmapWebmap.Activity.offer/3`). A step over all maps of the user
  # pairs the contracts of their maps and reads only this of each web map
  # to say where a flow goes on in another one.
  defp across(env) do
    for {id, e} <- env.by_id,
        SdmapSpec.Contract.concept(e.type) != nil,
        is_map(e.attributes["contract"]),
        e.attributes["contract"]["concept"] in ["call", "message"],
        n = env.numbers[id],
        n != nil,
        into: %{} do
      offers =
        for {_link, code, possible} <- SdmapReach.offerers(e, env.requests.reach),
            do: Activity.offer(code, possible, env)

      {id, [n, offers]}
    end
  end

  # The methods with a control flow of the classes that no bean
  # represents, other than synthetic ones (a lambda's body opens from the
  # method around it) and those whose activity a bean's file holds (the
  # behaviours of a bean that a factory method makes): the page opens the
  # activity of each from its class's box, whether or not a bean reaches
  # it.
  defp own_flows(env) do
    for {_, %{type: "function", attributes: attributes} = m} <- env.by_key,
        is_map(Map.get(attributes, "control_flow")),
        "synthetic" not in Map.get(attributes, "access", []),
        not Map.has_key?(env.files, m.id),
        Activity.class_file(m, env) != nil,
        do: m
  end

  # The file of each class that has methods with a control flow and that
  # no bean represents (see `SdmapWebmap.Activity.class_file/2`): `c-` and
  # a digest of its id.
  defp class_files(by_id, full_links) do
    beans = for %{type: "represents", to: to} <- full_links, into: MapSet.new(), do: to

    for {_, %{type: "function", parent: parent, attributes: attributes}} <- by_id,
        is_binary(parent) and is_map(Map.get(attributes, "control_flow")),
        not MapSet.member?(beans, parent),
        match?(%{type: "unit"}, by_id[parent]),
        uniq: true,
        into: %{},
        do: {parent, class_file(parent)}
  end

  # The interceptors of a framework that something intercepts, by the box they
  # are at (see `at_types/2`).
  defp provided(aspects, locations) do
    aspects.provided
    |> Map.keys()
    |> Enum.filter(&is_map_key(locations, &1))
    |> Enum.sort()
    |> Enum.group_by(fn id -> locations[id] |> elem(0) |> List.last() end)
  end

  # The file of the activity of each of them.
  defp provided_files(ctx),
    do: for({_box, ids} <- ctx.provided, id <- ids, into: %{}, do: {id, class_file(id)})

  defp class_file(id), do: "c-" <> binary_part(SdmapSpec.Id.digest(id), 0, 20)

  defp behaviour_items(%Box{behaviours: %{items: items}}), do: items
  defp behaviour_items(%Box{}), do: []

  # The methods of beans that are no behaviours (nor serve an entry), that
  # have a control flow, and that a method outside their bean calls, also
  # through dispatch: by the number of the bean.
  defp called_from_outside(full_links, ctx, beans, behaviours, implementations) do
    bean_of = fn id ->
      case ctx.by_id[id] do
        %{type: "function", parent: parent} when is_binary(parent) ->
          beans[ctx.numbers[parent]]

        _ ->
          nil
      end
    end

    # Of the beans that call a method (nil for code of no bean), two tell whether
    # one is not its own.
    callers =
      for %{type: "calls", from: from, to: to} <- full_links,
          bean = [bean_of.(from)],
          reduce: %{} do
        acc ->
          Map.update(acc, to, bean, &(&1 |> Enum.concat(bean) |> Enum.uniq() |> Enum.take(2)))
      end

    found =
      for {to, from} <- callers,
          callee <- [ctx.by_id[to] | Map.get(implementations, to, [])],
          callee != nil,
          bean = bean_of.(callee.id),
          bean != nil and from != [bean],
          not MapSet.member?(behaviours, callee.id),
          is_map(Map.get(callee.attributes, "control_flow")),
          do: {bean, callee}

    found
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {bean, methods} ->
      {bean, methods |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)}
    end)
  end

  # From which method to which code a call may lead that only may run.
  defp handed(links) do
    for %{type: "calls", attributes: %{"handed" => true}} = l <- links,
        into: MapSet.new(),
        do: {l.from, l.to}
  end

  # The methods that call a method of the application.
  defp calling(full_links, by_id) do
    for %{type: "calls", from: from, to: to} <- full_links,
        match?(%{type: "function"}, by_id[to]),
        into: MapSet.new(),
        do: from
  end

  defp activities(items, extra, own, env) do
    items
    |> Enum.flat_map(&shown_methods(&1, env.tables))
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
      "SDMAP_UML.",
      function,
      "(",
      Enum.intersperse(Enum.map(args, &json/1), ","),
      ");\n"
    ]
  end

  defp json({:json, written}), do: written

  defp json({:items, items}) do
    pairs = for {n, item} <- items, do: ["\"", Integer.to_string(n), "\":", json(item)]
    ["{", Enum.intersperse(pairs, ","), "}"]
  end

  defp json({:list, items}), do: ["[", items |> Enum.map(&json/1) |> Enum.intersperse(","), "]"]
  defp json(value), do: CanonicalJson.encode!(value)

  # That some of what the map describes was not read.
  defp unread(elements),
    do: if(Words.unread?(elements), do: %{"unread" => true}, else: %{})

  defp source(s),
    do: %{
      "id" => s.id,
      "type" => s.type,
      "mode" => Atom.to_string(s.mode),
      "snapshot" => s.snapshot
    }

  # Every box with the ids of the boxes above it, depth first.
  defp walk(%Box{} = box, chain) do
    chain = chain ++ [box.id]
    [{box, chain} | Enum.flat_map(box.children ++ cards(box), &walk(&1, chain))]
  end

  # The boxes of the cards of a diagram's lines (see `diagram/2`).
  defp cards(%Box{paths: paths}), do: for(%Path{card: %{box: b}} <- paths, do: b)

  # Digests of box ids as file names; long enough not to collide.
  defp hashes(boxes) do
    hashes =
      Map.new(boxes, fn {box, _} -> {box.id, binary_part(SdmapSpec.Id.digest(box.id), 0, 20)} end)

    if map_size(hashes) != hashes |> Map.values() |> Enum.uniq() |> length(),
      do: raise("box file names collide")

    hashes
  end

  # Where each element is shown first: the box files down to its box and
  # whether it is a member line there. A box comes before its children.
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

  # An interceptor that a framework provides for one type is at that type.
  defp at_types(locations, by_id) do
    for {id, type} <- SdmapUml.Aspects.at_types(Map.values(by_id)),
        place = locations[type],
        into: locations,
        do: {id, place}
  end

  # An element that a representer stands for and that no box shows lies
  # where its representer is: the class of a bean, and the methods its
  # class box would show (see `SdmapUml.Build`) that the bean does not show
  # as behaviours. Plain getters and setters are accesses of their field,
  # lambda bodies and static initializers no methods of their own.
  defp at_representers(locations, shadows, by_id) do
    for {id, by} <- shadows,
        not Map.has_key?(locations, id),
        operation?(by_id[id]),
        {:ok, {path, _member}} <- [Map.fetch(locations, by)],
        into: locations,
        do: {id, {path, 0}}
  end

  defp operation?(%{type: "function"} = m) do
    "synthetic" not in Map.get(m.attributes, "access", []) and
      m.attributes["kind"] != "static_initializer" and
      not match?(%{"name" => _, "access" => _}, m.attributes["property"])
  end

  defp operation?(_element), do: true

  # The contracts in the regions beside a bean.
  defp region_elements(%Box{regions: nil}), do: []

  defp region_elements(%Box{regions: regions}),
    do: for(r <- [regions.left, regions.right], r != nil, c <- r.items, do: c.element)

  # The lines of a box that may name an element: its own lines and the
  # names of its behaviours.
  defp member_lines(%Box{behaviours: nil} = box), do: box.lines
  defp member_lines(%Box{behaviours: bs} = box), do: box.lines ++ Enum.map(bs.items, & &1.line)

  # For each element number: its links out and in to shown elements, as
  # [direction, other element number, link type, possible]. A link to a
  # gRPC operation that the map shows as the same operation in another
  # namespace (see `SdmapUml.Build.same_operations/1`) goes to that one, once.
  # `places` has the place of each number in the order of the names.
  defp links(links, numbers, places, same) do
    number = fn id -> numbers[id] || numbers[same[id]] end

    links
    |> Enum.flat_map(fn l ->
      h = if SdmapReach.runs(l) == :possible, do: 1, else: 0
      type = link_label(l)

      case {number.(l.from), number.(l.to)} do
        {nil, _} -> []
        {_, nil} -> []
        {from, to} -> [{from, ["out", to, type, h]}, {to, ["in", from, type, h]}]
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {n, list} ->
      {n,
       list |> Enum.uniq() |> Enum.sort_by(fn [way, to | rest] -> [way, places[to] | rest] end)}
    end)
  end

  # The links of one element, as they are kept (see `view_files/2`).
  defp links(nil), do: []
  defp links(encoded), do: :erlang.binary_to_term(encoded)

  # The type of a link, of a dependency also its scope and when it holds, and
  # whether what it stands for happens later.
  defp link_label(%{type: "depends_on", attributes: attributes}) when attributes != %{} do
    notes =
      List.wrap(attributes["scope"]) ++
        if(attributes["optional"], do: ["optional"], else: []) ++
        for(profile <- attributes["profiles"] || [], do: "only with profile " <> profile)

    "depends_on (#{Enum.join(notes, ", ")})"
  end

  defp link_label(link) do
    later = SdmapReach.stored(link)
    link.type <> if(later, do: " (#{later})", else: "")
  end

  # For each method: the methods it calls, in order, as [method number,
  # number of the method's class], and the number of the bean that
  # represents that class, if any, for the sequence diagrams of the page
  # and the flows of behaviours. A call of a plain getter or setter (see
  # `SdmapUml`), which the page does not show as a method, is ["get" or
  # "set", the field's name, class number] and the bean, if any. The
  # calls of a lambda body (a synthetic method, which the page does not
  # show) count as calls of the method around it. Only shown methods.
  #
  # A dispatched call (a call node with `dispatch: true`) runs what
  # `SdmapReach.Dispatch.targets/5` gives for it, as in activities, at each
  # place in the control flow that makes it. With several targets, it is
  # ["alt", the called method's name with its class, [each target as a
  # call on the lifeline of its class, nil for a lambda], [the label of
  # each target]]; also with none for an extension point (see
  # `SdmapUml.Sequence.dispatches/3`), since more may come at run time. If
  # something intercepts a target, what `call_place/4` gives for each
  # follows, or for the called method if there is none, and then its number.
  # With one target, it is a call of it, on the lifeline of the class
  # that inherits it, if it does; but an alt of that target for a call on
  # `this` in the calls of a method for a class below its own (see
  # `calls_on/5`), so that the sequence names the class there.
  #
  # A run of calls that only prepare messages (see `SdmapUml.Prepare`) is
  # ["prepare", the label of the step], whether or not the page shows
  # the methods.
  #
  # A method lists its calls in the order of its control flow, each that
  # makes requests or publishes (see `SdmapUml.Requests`) as
  # ["request", technology and contract with the messages it sends (and
  # "(possible)" for links that are only possible), the messages it
  # receives, [the shown methods that handle it, each as a call], and
  # where one of them may not get it, unless the message says so, or gets it later or
  # under a condition, the mark of each that says so, else `nil`; the numbers of its contracts if it has no handler;
  # whether it sends a message; whether nothing comes back; and then what says so (see
  # `request_tail/5`)]. A
  # getter or setter of a class that no component represents (such as a
  # message) stays on the caller's lifeline.
  #
  # What the method itself reads or writes is ["access", what the step does, its
  # effects] at the step that does it, with `true` behind them if the call before it is
  # that step, such as of a service that works on the repository which the method gives it.
  #
  # Where a method goes on to what it intercepts (its step `proceed`), it
  # has ["proceed", [the first of the methods that run there, each as a
  # call], how many there are]. What it calls before and behind that is
  # there twice.
  #
  # What intercepts a step of a method (`scope.nodes`) is ["step", what runs
  # there (see `place_json/3`), what the step does, the calls of the step if it is
  # a call of the map, a mark if they do not always let it run]. An interceptor
  # that a framework provides has one such step for all that intercepts it.
  #
  # What runs only under a condition, again, until an exception or in
  # parallel is ["frame", what it is, such as "opt", [[when a part runs, its
  # calls], …]], as `SdmapUml.Frames` and `SdmapUml.Sequence` have it.
  # ["ends", text, whether by an exception] says how the calls before it end,
  # and ["note", text] what the method waits for.
  #
  # If the map has listeners that wait for the end of a transaction (`SdmapWebmap.AtEnd`), a
  # method that begins one ends with ["ended", [[how often, listener], …]], each as `row/4`
  # gives it, with `true` behind them where more are left out; what the code does in a lambda
  # that begins one is ["transaction", what that does with the one round it, its calls]; and
  # ["outside"] ends the calls of a method that only something without a transaction runs.
  defp calls(links, by_id, numbers, beans, dispatching, making, round, shared?) do
    {dispatches, dispatch, variants} = dispatching
    {builders, requests} = making
    {%{at_steps: at_steps} = aspects, proceeds, effects, structures} = round

    ordered = SdmapUml.Sequence.calls(links)
    ids = Map.new(numbers, fn {id, n} -> {n, id} end)

    env = %{
      ordered: ordered,
      possible: possible_code(links, by_id),
      by_id: by_id,
      by_key:
        for(e <- Map.values(by_id), e.type in ["function", "unit"], into: %{}, do: {e.key, e}),
      numbers: numbers,
      around: around(links, by_id, numbers),
      dispatches: dispatches,
      dispatch: dispatch,
      this: nil,
      caller: nil,
      builders: builders,
      requests: requests,
      aspects: Activity.Aspects.with_effects(aspects, effects),
      effects: effects,
      structures: structures,
      proceeds: proceeds,
      messages: messages(links, by_id),
      roots: roots(by_id),
      # What runs at the end of a transaction, if anything in the map waits for it.
      begins: if(waits?(links), do: SdmapUml.Sequence.begins(links)),
      components:
        for({c, b} <- beans, match?(%{type: "component"}, by_id[ids[b]]), into: %{}, do: {c, b})
    }

    # A method that goes on, reads or writes data itself, or with steps that something
    # intercepts, may call no other method of the map.
    froms =
      [ordered, requests.links, requests.accesses, proceeds, at_steps]
      |> Enum.flat_map(&Map.keys/1)

    made =
      froms
      |> Enum.uniq()
      |> Enum.filter(&(is_map_key(numbers, &1) and runs?(by_id[&1])))
      |> map_once({env, beans, variants}, shared?, fn from, {env, beans, variants} ->
        list = calls_json(from, env, beans)
        {from, list, calls_on(from, Map.get(variants, from, []), list, env, beans)}
      end)

    {made, ends} = with_ends(made, env, if(env.begins, do: alone(links, dispatches)))

    plain = Map.new(made, fn {from, list, _on} -> {from, list} end)

    provided =
      for {id, _entries} <- aspects.provided,
          is_map_key(numbers, id),
          place = Activity.Aspects.provided(env.aspects, id),
          into: %{},
          do: {id, [["step", place_json(place, %{env | caller: by_id[id]}, beans), nil, [], ""]]}

    on = for {from, _list, on} <- made, on != %{}, into: %{}, do: {from, on}

    {Map.merge(plain, provided), on, ends}
  end

  defp waits?(links), do: Enum.any?(links, &(Transaction.end_of(&1) != nil))

  # The methods that only something from outside runs, which surely comes without a
  # transaction.
  defp alone(links, dispatches) do
    called =
      for l <- links, l.type == "calls", into: MapSet.new(), do: l.to

    called =
      for {_, methods} <- dispatches, is_list(methods), m <- methods, into: called, do: m.id

    entries =
      for l <- links,
          l.type in ["exposes", "handles", "listens"],
          not MapSet.member?(called, l.from),
          reduce: %{} do
        all -> Map.update(all, l.from, Transaction.entered(l), &(&1 && Transaction.entered(l)))
      end

    for {id, :none} <- entries, into: MapSet.new(), do: id
  end

  # The calls made, with what runs at the end of each transaction (`SdmapWebmap.AtEnd`).
  # Also these by the method or lambda.
  defp with_ends(made, _env, nil),
    do: {for({from, {list, _items}, on} <- made, do: {from, list, calls_only(on)}), %{}}

  defp with_ends(made, env, alone) do
    rows =
      for(
        {from, {_, items}, on} <- made,
        {class, items} <- [{nil, items} | class_items(on)],
        into: %{},
        do: {{from, class}, items}
      )
      |> AtEnd.rows()

    lambdas =
      for {{_from, to}, scope} <- env.begins,
          Transaction.opens?(scope, nil),
          into: MapSet.new(),
          do: to

    ends =
      for {{id, nil}, rows} <- rows, id in lambdas or begins?(id, env), into: %{}, do: {id, rows}

    made =
      for {from, {list, _items}, on} <- made do
        outside = if from in alone and is_map_key(rows, {from, nil}), do: [["outside"]], else: []

        {from, ended(list, {from, nil}, rows) ++ outside,
         Map.new(on, fn {n, {class, {list, _items}}} ->
           {n, ended(list, {from, class}, rows) ++ outside}
         end)}
      end

    {made, ends}
  end

  defp begins?(id, env), do: env.aspects |> Activity.Aspects.scope(id) |> Transaction.opens?(nil)

  defp calls_only(on), do: Map.new(on, fn {n, {_class, {list, _items}}} -> {n, list} end)
  defp class_items(on), do: for({_n, {class, {_list, items}}} <- on, do: {class, items})

  # The places for what runs at the end, with that.
  defp ended(calls, {from, _class} = key, rows) do
    Enum.flat_map(calls, fn
      ["ended", id] ->
        ended_json(rows[if(id == from, do: key, else: {id, nil})])

      ["transaction", scope, calls] ->
        [["transaction", scope, ended(calls, key, rows)]]

      ["frame", name, parts] ->
        [["frame", name, for([text, calls] <- parts, do: [text, ended(calls, key, rows)])]]

      ["step", place, text, calls, mark] ->
        [["step", place, text, ended(calls, key, rows), mark]]

      call ->
        [call]
    end)
  end

  defp ended_json(nil), do: []
  defp ended_json(rows), do: [["ended", Enum.map(rows, &row_json/1)]]

  defp row_json(:more), do: true
  defp row_json({how, %{json: json}}), do: [to_string(how), json]

  # Whether an element is code, such as a method or a routine of a database, and no part
  # of the code.
  defp runs?(nil), do: false
  defp runs?(%{type: "unit"}), do: false
  defp runs?(%{type: type}), do: SdmapSpec.Contract.concept(type) == nil

  # The generated methods, such as the body of a lambda, that a method only possibly
  # runs, with that method.
  defp possible_code(links, by_id) do
    for %{type: "calls"} = l <- links,
        SdmapReach.runs(l) == :possible,
        synthetic?(by_id[l.to]),
        into: MapSet.new(),
        do: {l.from, l.to}
  end

  defp synthetic?(%{attributes: attributes}),
    do: "synthetic" in Map.get(attributes, "access", [])

  defp synthetic?(nil), do: false

  # The packages of the application, for the names it hides.
  defp roots(by_id) do
    for %{type: "namespace", key: k} <- Map.values(by_id),
        into: MapSet.new(),
        do: Activity.root(k)
  end

  defp calls_json(from, env, beans) do
    env = %{env | caller: env.by_id[from]}
    steps = from |> method_calls(env, [from]) |> prepare_steps() |> uniq_calls()
    list = Enum.flat_map(steps, &call_json(&1, env, beans))

    if env.begins do
      {list ++ if(begins?(from, env), do: [["ended", from]], else: []),
       AtEnd.items(steps, reader(env, beans))}
    else
      {list, []}
    end
  end

  # What the steps of a method do for the end of a transaction.
  defp reader(env, beans) do
    %{
      call: fn id, class ->
        called = env.by_id[id]
        class = class && env.by_id[class]
        scope = Activity.Aspects.scope(env.aspects, called, env.caller, class && class.key)

        if scope in [:joins, nil] and not async?(called, env.caller, env),
          do: [{id, class && class.id}],
          else: []
      end,
      sent: fn links ->
        case SdmapUml.Requests.listens(links, env.requests) do
          [] ->
            []

          all ->
            event = event(links, env, beans)
            Enum.flat_map(all, &sent_to(&1, event, env, beans))
        end
      end
    }
  end

  # What holds for all listeners of what the code sends with `links`.
  defp event(links, env, beans) do
    [["request", label, _reply, _handlers | _]] = call_json({:request, links}, env, beans)

    names =
      for l <- links, c = env.by_id[l.to], uniq: true, do: SdmapUml.Requests.contract_name(c)

    any_order =
      for {_moment, :any, [_, _ | _] = all} <- SdmapUml.Requests.groups(links, env.requests) || [],
          one <- all,
          into: MapSet.new(),
          do: elem(one, 0).id

    possible =
      for {h, possible, _} <- SdmapUml.Requests.handlers(links, env.requests),
          into: %{},
          do: {h.id, possible}

    %{
      label: label,
      contract: Enum.join(names, " | "),
      unsure?: Enum.all?(links, &SdmapReach.unsure?/1),
      open?: Enum.all?(links, &one_way?(&1, env)),
      any_order: any_order,
      possible: possible
    }
  end

  # A listener that runs for what the code sends: at the end of the transaction, with what
  # it sends itself, if it runs in that still, or at once.
  defp sent_to({link, code}, event, env, beans) do
    goes_on =
      if Activity.Aspects.scope(env.aspects, code, nil, nil) in [:joins, nil],
        do: [{:call, {code.id, nil}}],
        else: []

    told? = is_map_key(link.attributes, "fallback")

    case Transaction.settle(link, Transaction.enter(nil, :joins)) do
      {:now, _} ->
        if Concurrent.at_once?(link), do: goes_on, else: []

      {at, link} ->
        row({at, link, code, told?}, event, env, beans) ++
          if(at == :before, do: goes_on, else: [])
    end
  end

  # As the page gets it: [when it runs, what the code sends, the listener as a call, its
  # mark, whether nothing comes back, its effects, what to say of the order of the listeners].
  defp row({at, link, code, told?}, event, env, beans) do
    possible = if told?, do: SdmapReach.unsure?(link), else: event.possible[code.id]
    received = SdmapReach.Words.received(link)
    mark = received_mark(possible and not event.unsure?, received)
    said = if code.id in event.any_order, do: SdmapReach.Words.any_order(), else: ""

    for id <- List.wrap(shown(code.id, env)), call <- call_json(id, env, beans) do
      effects = row_effects(code.id, :always, env)

      {:row,
       %{
         at: at,
         id: code.id,
         contract: event.contract,
         mark: if(event.unsure?, do: received_mark(true, received), else: mark),
         json: [to_string(at), event.label, call, mark, event.open?, effects, said]
       }}
    end
  end

  # The calls of a method that runs for an object of a class below its
  # own (see `SdmapReach.Dispatch.variants/1`), by the class's number, where
  # they differ.
  defp calls_on(from, classes, plain, env, beans) do
    for class <- classes,
        n = env.numbers[class.id],
        n != nil,
        {list, _items} = made = calls_json(from, %{env | this: class}, beans),
        list != elem(plain, 0),
        into: %{},
        do: {Integer.to_string(n), {class.id, made}}
  end

  # The calls of a method in the order of its control flow, in the frames of its
  # branches and loops (`SdmapUml.Frames`), with the calls that make requests in
  # their place. `seen` are the method and, for a lambda, those round it.
  defp method_calls(id, env, seen) do
    method = env.by_id[id]
    flow = method.attributes["control_flow"] || %{}
    nodes = flow["nodes"] || []

    placement = SdmapUml.Requests.place(method, env.requests)

    at = %{
      method: method,
      seen: seen,
      placement: placement,
      accesses: Activity.accesses(placement, %{env | caller: method}),
      proceeds: Order.proceeds(method.attributes),
      steps: Activity.Aspects.at_steps(env.aspects, id),
      concurrent: Concurrent.read(flow),
      places: Order.places(flow),
      runs: if(nodes == [], do: %{}, else: Order.runs(flow))
    }

    steps =
      for {node, i} <- Enum.with_index(nodes),
          [key] <- [[if(node["kind"] in ["call", "create"], do: node["method"])]],
          key != nil or is_map_key(at.steps, i) or is_map_key(at.placement.behind, i) or
            is_map_key(at.placement.returned, i),
          do: step_calls(node, key, i, at, env)

    (steps ++ unplaced(id, Order.calls_and_creates(flow), env, seen))
    |> Enum.reject(&match?({_, {_, _, {_, _, {_, []}}}}, &1))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
    |> then(&MethodRun.arrange(method, at.concurrent, &1))
    |> in_frames(method)
    |> Enum.concat(at_end(at, nodes))
  end

  # What the method does somewhere, and what the framework sends once it is over. Of code
  # without a control flow, such as a routine of a database, that is all there is.
  defp at_end(%{placement: %{unplaced: requests}, accesses: accesses}, []),
    do: access(accesses[nil], nil, false) ++ request(requests)

  defp at_end(%{placement: %{ended: ended}, accesses: accesses}, _nodes) do
    {failed, sent} = Enum.split_with(ended, &(Order.after_method(&1) == "after_throwing"))

    access(accesses[nil], nil, false) ++
      request(sent) ++
      if(failed == [], do: [], else: [{:frame, "opt", [{"if it fails", request(failed)}]}])
  end

  # A step for `Concurrent.arrange/2` with the calls at the node `i`, and
  # where it stands: a lambda's body where it runs.
  defp step_calls(node, key, i, %{method: %{id: id} = method, seen: seen} = at, env) do
    calls = placed_calls(key, i, {{id, {node, i}}, seen}, at.placement, env)
    handed = Enum.flat_map(node["handed"] || [], &call_of(env.by_key[&1], {id, nil}, seen, env))
    access = access(at.accesses[i], node, calls != [])
    calls = at_step(at.steps[i], node, calls ++ access ++ handed) ++ proceed(i == at.proceeds, id)

    starts? =
      Concurrent.starts?(at.concurrent, key) or async?(env.by_key[key], method, env) or
        unanswered?(at.placement, i)

    {place, _how} = at.places[key] || {i, nil}
    run = Map.get(at.runs, i, i)
    {{run, i}, {if(starts?, do: place, else: run), starts?, {run, i, {run, calls}}}}
  end

  # The calls that no node of the control flow makes, such as those that code
  # outside the map makes, each behind the call before it.
  defp unplaced(id, nodes, env, seen) do
    env.ordered
    |> Map.get(id, [])
    |> Enum.with_index()
    |> Enum.flat_map_reduce(-1, fn {to, n}, last ->
      target = env.by_id[to]

      case target && nodes[target.key] do
        nil ->
          {[
             {{last, {n}}, {nil, false, {nil, {n}, {nil, call_of(target, {id, nil}, seen, env)}}}}
           ], last}

        [node | _] ->
          {[], node}
      end
    end)
    |> elem(0)
  end

  defp call_of(nil, _site, _seen, _env), do: []

  defp call_of(target, site, seen, env) do
    prepared = SdmapUml.Prepare.step(target.key, env.builders)

    cond do
      prepared -> [{:prepare, [prepared]}]
      target.id in seen -> []
      true -> visible_call(site, target.id, target, env, seen)
    end
  end

  defp async?(nil, _method, _env), do: false

  defp async?(called, method, env),
    do: Activity.Aspects.async?(env.aspects, called.id, called.parent, method, env.by_id)

  # The calls of the steps as they run, in the frames of the blocks.
  defp in_frames(parts, method), do: Enum.flat_map(parts, &in_frame(&1, method))

  defp in_frame({:row, places}, _method), do: all_calls(places)
  defp in_frame({:jumps, places}, _method), do: [{:text, Frames.no_blocks()} | all_calls(places)]
  defp in_frame({:apart, places}, _method), do: apart(places)

  defp in_frame({:blocks, blocks, at}, method),
    do: blocks |> Frames.read(method) |> Enum.flat_map(&at_nodes(&1, at))

  defp in_frame({:parallel, parts}, method) do
    [
      {:frame, "par",
       for({kind, parts} <- parts, do: {SdmapUml.Sequence.part(kind), in_frames(parts, method)})}
    ]
  end

  defp in_frame({note, places}, _method), do: [{:note, note, all_calls(places)}]

  defp all_calls(places), do: Enum.flat_map(places, &elem(&1, 1))

  defp at_nodes({:node, i}, at), do: all_calls(at[i])

  defp at_nodes({:frame, name, parts}, at) do
    parts = for {text, on} <- parts, do: {text, Enum.flat_map(on, &at_nodes(&1, at))}
    [{:frame, name, parts}]
  end

  defp at_nodes(ends, _at), do: [ends]

  defp apart(places) do
    Enum.flat_map(places, fn
      {nil, calls} -> calls
      {_node, calls} -> [{:frame, "opt", [{"condition unknown", calls}]}]
    end)
  end

  defp placed_calls(key, i, caller, placement, env),
    do:
      placed_call(key, i, caller, placement, env) ++
        request(placement.behind[i]) ++ request(placement.returned[i])

  defp placed_call(nil, _i, _caller, _placement, _env), do: []
  defp placed_call(_key, i, _caller, %{joined: joined}, _env) when is_map_key(joined, i), do: []

  defp placed_call(key, i, {site, seen}, placement, env) do
    case placement.calls[i] do
      [_ | _] = links ->
        [{:request, links}]

      nil ->
        prepared = SdmapUml.Prepare.step(key, env.builders)

        if prepared,
          do: [{:prepare, [prepared]}],
          else: call_of(env.by_key[key], site, seen, env)
    end
  end

  # Whether the method goes on before a request made there is answered.
  defp unanswered?(%{calls: calls, behind: behind}, i),
    do: Enum.any?((calls[i] || []) ++ (behind[i] || []), &Concurrent.goes_on?/1)

  defp request(links) when links in [nil, []], do: []
  defp request(links), do: [{:request, links}]

  # What the method itself reads or writes at `node`, by what it `calls?` there or alone.
  defp access(nil, _node, _calls?), do: []
  defp access(effects, node, calls?), do: [{:access, node, effects, calls?}]

  # The calls of a step with what intercepts it.
  defp at_step(step, _node, calls) when step in [nil, {[], []}], do: calls
  defp at_step(step, node, calls), do: [{:at_step, step, node, calls}]

  defp proceed(here?, id), do: if(here?, do: [{:proceed, id}], else: [])

  # Each call once in a row of steps, except steps that prepare a message and
  # requests, which stand where they happen. A row ends where a frame or the
  # place where the code goes on to what it intercepts (the first, if a method
  # that it calls, such as a lambda, has it too) stands between.
  defp uniq_calls(calls, seen \\ %{}) do
    {kept, _seen} =
      Enum.reduce(calls, {[], seen}, fn
        {:frame, name, parts}, {acc, seen} ->
          round = Map.take(seen, [:proceed])
          parts = for {text, calls} <- parts, do: {text, uniq_calls(calls, round)}
          parts = Enum.reject(parts, &match?({_text, []}, &1))
          if parts == [], do: {acc, seen}, else: {[{:frame, name, parts} | acc], round}

        {:transaction, scope, id, calls}, {acc, seen} ->
          round = Map.take(seen, [:proceed])
          {[{:transaction, scope, id, uniq_calls(calls, round)} | acc], round}

        {:proceed, _} = c, {acc, seen} ->
          if seen[:proceed], do: {acc, seen}, else: {[c | acc], %{proceed: true}}

        c, {acc, seen} when is_binary(c) or elem(c, 0) in [:alt, :on, :state] ->
          if seen[c], do: {acc, seen}, else: {[c | acc], Map.put(seen, c, true)}

        c, {acc, seen} ->
          {[c | acc], seen}
      end)

    Enum.reverse(kept)
  end

  # The names of the messages each contract carries: those it takes
  # (requests) and those it gives back, sorted.
  defp messages(links, by_id) do
    for %{type: "carries", from: from, to: to, attributes: a} <- links,
        %{name: name} <- [by_id[to]],
        response <- SdmapSpec.Carries.responses(a),
        side = if(response, do: :out, else: :in),
        reduce: %{} do
      acc ->
        Map.update(
          acc,
          from,
          %{side => [name]},
          &Map.update(&1, side, [name], fn l -> Enum.sort([name | l]) end)
        )
    end
  end

  defp call_json({:alt, called, methods}, env, beans) do
    shown =
      for m <- methods,
          Map.has_key?(env.numbers, m.id),
          c <- call_json(m.id, env, beans),
          do: {c, call_place(m, nil, env, beans)}

    alt_json(called, shown, [], env, beans)
  end

  defp call_json({:alt, called, {owner, _i}, targets}, env, beans) do
    shown =
      for {class, m} <- targets,
          class == nil or Map.has_key?(env.numbers, m.id),
          do:
            {{target_json(class, m, env, beans), call_place(m, class && class.key, env, beans)},
             target_label(class, m, owner, env)}

    {rows, labels} = Enum.unzip(shown)
    alt_json(called, rows, [labels], env, beans)
  end

  defp call_json({:on, method, class}, env, beans),
    do: [target_json(env.by_id[class], env.by_id[method], env, beans)]

  defp call_json({:frame, name, parts}, env, beans) do
    parts =
      for {text, calls} <- parts, do: [text, Enum.flat_map(calls, &call_json(&1, env, beans))]

    [["frame", name, parts]]
  end

  # What the code does in a transaction that it begins with a lambda.
  defp call_json({:transaction, scope, id, calls}, env, beans) do
    calls = Enum.flat_map(calls, &call_json(&1, env, beans))
    ends = if Transaction.opens?(scope, nil), do: [["ended", id]], else: []
    [["transaction", to_string(scope), calls ++ ends]]
  end

  defp call_json({:ends, how, text}, _env, _beans), do: [["ends", text, how in [:throw, :fail]]]
  defp call_json({:text, text}, _env, _beans), do: [["note", text]]

  defp call_json({:note, kind, calls}, env, _beans) do
    case Enum.flat_map(calls, &names_of(&1, env)) do
      [] -> []
      names -> [["note", SdmapUml.Sequence.note(kind, names)]]
    end
  end

  defp call_json({:proceed, id}, env, beans) do
    {methods, count} = Map.get(env.aspects.intercepted, id, {[], 0})
    shown = for m <- methods, Map.has_key?(env.numbers, m), c <- call_json(m, env, beans), do: c
    [["proceed", shown, count]]
  end

  defp call_json({:at_step, step, node, calls}, env, beans) do
    {place, runs} = Activity.Aspects.step(env.aspects, step)
    mark = SdmapUml.Aspects.mark(runs)
    text = node && String.trim((Activity.step_label(node, env) || "") <> mark)
    calls = Enum.flat_map(calls, &call_json(&1, env, beans))
    [["step", place_json(place, env, beans), text, calls, mark]]
  end

  defp call_json({:prepare, prepared}, _env, _beans),
    do: [["prepare", SdmapUml.Prepare.label(prepared)]]

  defp call_json({:access, node, effects, calls?}, env, _beans) do
    text = (node && Activity.step_label(node, env)) || "data access"
    effects = effects |> Activity.beside(env) |> with_structures(env)
    [["access", text, effects] ++ if(calls?, do: [true], else: [])]
  end

  defp call_json({:request, links}, env, beans) do
    unsure? = Enum.all?(links, &SdmapReach.unsure?/1)
    contracts = for l <- links, c = env.by_id[l.to], c != nil, uniq: true, do: c

    sent = Enum.flat_map(contracts, &(get_in(env.messages, [&1.id, :in]) || []))
    received = Enum.flat_map(contracts, &(get_in(env.messages, [&1.id, :out]) || []))

    waits = waits(links, unsure?, env)

    handlers =
      for {h, possible, received} <- SdmapUml.Requests.handlers(links, env.requests),
          id = shown(h.id, env),
          c <- call_json(id, env, beans),
          uniq: true,
          do: {c, received_mark(possible and not unsure?, received), Map.get(waits, h.id, 0)}

    order =
      with [_, _ | _] <- handlers,
           [_ | _] = all <- SdmapUml.Requests.groups(links, env.requests),
           do: listeners(all, handlers, env, beans),
           else: (_ -> SdmapUml.Requests.order(links, env.requests) == :fixed)

    marks = Enum.map(handlers, &elem(&1, 1))
    ends = if waits != %{}, do: Enum.map(handlers, &elem(&1, 2))
    handlers = Enum.map(handlers, &elem(&1, 0))

    [
      [
        "request",
        request_label(contracts, sent) <>
          if(unsure?, do: SdmapUml.Aspects.mark(:possible), else: ""),
        received |> Enum.uniq() |> Enum.join(", "),
        handlers
      ] ++
        request_tail(
          handlers,
          if(Enum.any?(marks, &(&1 != "")), do: marks),
          contracts,
          Enum.all?(links, &one_way?(&1, env)),
          {env.numbers, order, ends, SdmapUml.Requests.unserved(links, env.requests)}
        )
    ]
  end

  defp call_json({:state, kind, field, class}, env, _beans) do
    case env.numbers[class] do
      nil -> []
      n -> [with_bean([kind, field, n], n, env.components)]
    end
  end

  defp call_json(to, env, beans) do
    class = class_number(env.by_id[to], env.numbers) || env.numbers[to]
    [with_bean([env.numbers[to], class], class, beans)]
  end

  # The listeners that wait for the end of a transaction, each with `without_end/2`.
  defp waits(links, unsure?, env) do
    for {link, code} <- SdmapUml.Requests.listens(links, env.requests),
        Transaction.end_of(link) != nil,
        into: %{},
        do: {code.id, without_end(link, unsure?)}
  end

  # What a listener that waits for the end of a transaction does without one: its mark if it
  # runs at once, `false` if it does not run, `true` if the map does not tell.
  defp without_end(link, unsure?) do
    case Transaction.settle(link, :none) do
      {:now, link} ->
        received_mark(SdmapReach.unsure?(link) and not unsure?, SdmapReach.Words.received(link))

      {:never, _link} ->
        false

      {nil, _link} ->
        true
    end
  end

  defp received_mark(false, []), do: ""

  defp received_mark(possible, received),
    do: SdmapUml.Aspects.mark(if(possible, do: :possible, else: :always), received)

  # The method that the page shows for one: for a lambda, the method around it.
  defp shown(id, env) do
    if is_map_key(env.numbers, id),
      do: id,
      else: env.around[id] && shown(env.around[id], %{env | around: Map.delete(env.around, id)})
  end

  # The methods that make the lambdas that the page does not show.
  defp around(links, by_id, numbers) do
    for %{type: "calls", from: from, to: to} <- links,
        not is_map_key(numbers, to),
        %{attributes: attributes} <- [by_id[to]],
        "synthetic" in Map.get(attributes, "access", []),
        into: %{},
        do: {to, from}
  end

  # The listeners of an event that run at the same moment, by their places in `handlers`:
  # [what to say of their order, the places], with `true` for one in a thread of its own.
  defp listeners(groups, handlers, env, beans) do
    places = handlers |> Enum.with_index() |> Map.new(fn {{c, _, _}, k} -> {c, k} end)

    for {moment, order, all} <- groups do
      at =
        for {h, _, _} <- all, id = shown(h.id, env), c <- call_json(id, env, beans), do: places[c]

      said = if order == :any, do: SdmapReach.Words.any_order(), else: ""
      [said, Enum.uniq(at)] ++ if(moment == :beside, do: [true], else: [])
    end
  end

  # Where one of the handlers may not get the request; with none in the map,
  # the numbers of its contracts, by which the page finds where it goes on in other
  # maps (`uml/across.json`); whether it sends a message; whether nothing comes
  # back; and with none in the map what says so, else the listeners of an event
  # by when they run (`listeners/4`), else whether several
  # run one after another in a known order; and which wait
  # for the end of the transaction (`without_end/2`), each or 0. What is empty
  # at the end is left out if the map has a handler.
  defp request_tail([], _possible, contracts, unanswered?, {numbers, _order, _ends, none}) do
    message? = Enum.any?(contracts, &(&1.type == "channel"))
    contracts = Enum.sort_by(contracts, &{&1.name, &1.id})
    [nil, for(c <- contracts, n = numbers[c.id], do: n), message?, unanswered?, none]
  end

  defp request_tail(handlers, possible, contracts, unanswered?, {_numbers, order, ends, _none}) do
    message? = Enum.any?(contracts, &(&1.type == "channel"))
    tail = [possible, [], message?, unanswered?]

    several? = message? and match?([_, _ | _], handlers)

    cond do
      ends != nil -> tail ++ [order, ends]
      several? or unanswered? -> if(order, do: tail ++ [order], else: tail)
      true -> List.wrap(possible && [possible])
    end
  end

  defp one_way?(link, env) do
    offers = SdmapReach.offerers(env.by_id[link.to], env.requests.reach)
    Concurrent.unanswered?(link, Enum.map(offers, &elem(&1, 0)))
  end

  # An alt of `rows`, each a target with what runs there; with none, that is
  # what the called method has, with its number. `labels` holds the guards, if
  # any.
  defp alt_json(called, [], _labels, env, beans) do
    place = call_place(called, nil, env, beans)
    [["alt", called_name(called, env.by_id), [], [], place && [place], env.numbers[called.id]]]
  end

  defp alt_json(called, rows, labels, env, _beans) do
    {shown, places} = Enum.unzip(rows)
    alt = ["alt", called_name(called, env.by_id), shown]

    if Enum.all?(places, &is_nil/1),
      do: [alt ++ labels],
      else: [alt ++ if(labels == [], do: [[]], else: labels) ++ [places]]
  end

  # What runs at a call of `method` (on an object of the class with the
  # key `class`), as `place_json/3` gives it, with a mark behind it if that does not
  # always let it run; nil without any.
  defp call_place(method, class, env, beans) do
    case Activity.Aspects.call(env.aspects, method.id, method.parent, env.caller, class) do
      {{[:place], nil}, :always} -> nil
      {place, :always} -> place_json(place, env, beans)
      {place, runs} -> place_json(place, env, beans) ++ [SdmapUml.Aspects.mark(runs)]
    end
  end

  # What runs at a place (see `SdmapWebmap.Activity.Aspects`), as `[items, also]`:
  # each item `null` for the place itself, a step `[method, class, bean, label, kind,
  # note, effects]`, or `[step, items]` for code round the items.
  defp place_json({items, also}, env, beans), do: [items_json(items, env, beans), also]

  defp items_json(items, env, beans) do
    Enum.flat_map(items, fn
      :place ->
        [nil]

      {:step, entry} ->
        [step_json(entry, entry.label, entry.link.from, env, beans)]

      {:part, entry, side, key} ->
        case step_json(entry, "#{side} proceed()", key, env, beans) do
          [_, _, _, _, _, _, []] -> []
          step -> [step]
        end

      {:round, entry, inner} ->
        [[step_json(entry, entry.label, nil, env, beans), items_json(inner, env, beans)]]
    end)
  end

  defp step_json(entry, label, key, env, beans) do
    id = entry.link.from
    n = env.numbers[id]
    class = class_number(env.by_id[id], env.numbers) || n
    note = if label == entry.label, do: Activity.Aspects.note(entry)
    effects = if key, do: row_effects(key, SdmapUml.Aspects.reached(entry), env), else: []
    [n, class, beans[class], label, entry.kind, note, effects]
  end

  # The effects beside a row, with their structures by number.
  defp row_effects(key, runs, env),
    do: key |> Activity.row_effects(runs, env) |> with_structures(env)

  defp with_structures(effects, env) do
    for effect <- effects do
      case effect do
        [_, _, _, _, _, {:structure, key} | _] ->
          List.replace_at(effect, 5, env.structures[key])

        effect ->
          effect
      end
    end
  end

  # What a note names a call by.
  defp names_of(id, env) when is_binary(id), do: [env.by_id[id].name]
  defp names_of({:on, id, _class}, env), do: [env.by_id[id].name]
  defp names_of({:alt, called, _}, _env), do: [called.name]
  defp names_of({:alt, called, _, _}, _env), do: [called.name]
  defp names_of({:request, links}, env), do: for(l <- links, c = env.by_id[l.to], do: c.name)

  defp names_of({:at_step, _step, _node, calls}, env),
    do: Enum.flat_map(calls, &names_of(&1, env))

  defp names_of({:transaction, _scope, _id, calls}, env),
    do: Enum.flat_map(calls, &names_of(&1, env))

  defp names_of({:frame, _name, parts}, env),
    do: for({_kind, calls} <- parts, call <- calls, name <- names_of(call, env), do: name)

  defp names_of(_call, _env), do: []

  # "grpc Pricing/GetQuote (Basket)": technology, contract (a gRPC method
  # without its package) and the messages it sends.
  defp request_label(contracts, sent) do
    names =
      contracts
      |> Enum.map(fn c ->
        tech = get_in(c.attributes, ["contract", "technology"])
        name = SdmapUml.Requests.contract_name(c)
        if tech, do: tech <> " " <> name, else: name
      end)
      |> Enum.uniq()
      |> Enum.join(" | ")

    case Enum.uniq(sent) do
      [] -> names
      list -> names <> " (" <> Enum.join(list, ", ") <> ")"
    end
  end

  defp with_bean(call, class, beans) do
    case beans[class] do
      nil -> call
      bean -> call ++ [bean]
    end
  end

  # For each shown class that a shown bean represents: the bean's number
  # (the lowest, if several represent it). Generated code (a setup
  # component of kind `descriptors`) is no bean: calls of it are internal.
  defp beans(links, numbers, by_id) do
    for %{type: "represents", from: bean, to: class} <- links,
        not generated_code?(by_id[bean]),
        b = numbers[bean],
        c = numbers[class],
        b != nil and c != nil,
        reduce: %{} do
      acc -> Map.update(acc, c, b, &min(&1, b))
    end
  end

  # A target of a dispatched call as a call: on the lifeline of the
  # class (and the bean that represents it), nil for a lambda.
  defp target_json(nil, _method, _env, _beans), do: nil

  defp target_json(class, method, env, beans) do
    n = env.numbers[class.id] || class_number(method, env.numbers)
    with_bean([env.numbers[method.id], n], n, beans)
  end

  # The guard of a target, as the branches of activities name it; a
  # lambda of the caller's own class (`owner`) without the class.
  defp target_label(nil, %{parent: owner} = method, owner, _env),
    do: method |> SdmapUml.Sequence.alternative("") |> String.trim()

  defp target_label(nil, method, _owner, env) do
    class =
      case env.by_id[method.parent] do
        %SdmapSdk.Element{type: "unit"} = c -> SdmapReach.Dispatch.class_name(env.dispatch, c)
        _ -> method.parent || method.key
      end

    SdmapUml.Sequence.alternative(method, class)
  end

  defp target_label(class, _method, _owner, env),
    do: SdmapReach.Dispatch.class_name(env.dispatch, class)

  # `site` is the id of the calling method and the node of its control flow
  # that makes the call with its index, or nil.
  defp visible_call({id, node}, to, target, env, seen) do
    if synthetic?(target) do
      calls = method_calls(to, env, [to | seen])
      scope = env.begins[{id, to}]
      calls = if scope, do: [{:transaction, scope, to, calls}], else: calls
      if MapSet.member?(env.possible, {id, to}), do: Enum.map(calls, &possibly/1), else: calls
    else
      case Map.get(env.dispatches, {id, to}) do
        :unused -> unused_call(to, target, env.by_id[id])
        methods -> followed_call({id, node}, to, target, methods, env)
      end
    end
  end

  # What a step does in code that only possibly runs is only possible.
  defp possibly({:access, node, effects, calls?}),
    do: {:access, node, Activity.possibly(effects), calls?}

  defp possibly({:request, links}),
    do: {:request, Enum.map(links, &put_in(&1.attributes["runs"], "possible"))}

  defp possibly({:frame, name, parts}),
    do: {:frame, name, for({text, calls} <- parts, do: {text, Enum.map(calls, &possibly/1)})}

  defp possibly({:transaction, scope, id, calls}),
    do: {:transaction, scope, id, Enum.map(calls, &possibly/1)}

  defp possibly({:at_step, step, node, calls}),
    do: {:at_step, step, node, Enum.map(calls, &possibly/1)}

  defp possibly(call), do: call

  # A helper of the same class that does nothing has no step.
  defp unused_call(_to, %{parent: class}, %{parent: class}), do: []
  defp unused_call(to, _target, _caller), do: [to]

  defp followed_call({id, node}, to, target, methods, env) do
    case dispatched(node, target, env.by_id[id], is_list(methods), env) do
      :plain -> plain_call(to, target, methods, env)
      call -> [call]
    end
  end

  defp plain_call(to, target, methods, env) do
    cond do
      is_list(methods) -> [{:alt, target, methods}]
      Map.has_key?(env.numbers, to) -> [to]
      accessor = state_access(target) -> [accessor]
      true -> []
    end
  end

  # What the node of a dispatched call of `target` runs: :plain if that is
  # `target` itself (or, unless it is an extension point, nothing the map
  # knows), and for any other node.
  defp dispatched(
         {%{"kind" => "call", "dispatch" => true, "method" => key} = node, i},
         %{key: key} = target,
         caller,
         extension?,
         env
       ) do
    env.dispatch
    |> SdmapReach.Dispatch.targets(target, node, caller, env.this)
    |> site_call(target, {caller.parent, i}, mode(extension?, node, env))
  end

  defp dispatched(_node, _target, _caller, _extension?, _env), do: :plain

  # How a call with no or one target shows: :this for a call on `this`
  # where the method runs for an object of a class below its own.
  defp mode(_extension?, %{"this" => true}, %{this: %SdmapSdk.Element{}}), do: :this
  defp mode(extension?, _node, _env), do: extension?

  # On `this`, for an object of a class below the method's own, a call
  # with one target stays an alt, so that the sequence names the class.
  defp site_call([{_class, _m}] = targets, target, i, :this), do: {:alt, target, i, targets}
  defp site_call([], target, i, true), do: {:alt, target, i, []}
  defp site_call([], _target, _i, _mode), do: :plain
  defp site_call([{nil, _lambda}] = targets, target, i, _), do: {:alt, target, i, targets}

  defp site_call([{class, m}], target, _i, _) do
    if m.id == target.id and class.id == target.parent, do: :plain, else: {:on, m.id, class.id}
  end

  defp site_call(targets, target, i, _), do: {:alt, target, i, targets}

  # Joins each run of calls that prepare messages into one step.
  defp prepare_steps(calls) do
    calls
    |> Enum.reduce([], fn
      {:frame, name, parts}, acc ->
        [{:frame, name, for({text, calls} <- parts, do: {text, prepare_steps(calls)})} | acc]

      {:transaction, scope, id, calls}, acc ->
        [{:transaction, scope, id, prepare_steps(calls)} | acc]

      {:prepare, more}, [{:prepare, before} | acc] ->
        [{:prepare, SdmapUml.Prepare.join(before, more)} | acc]

      call, acc ->
        [call | acc]
    end)
    |> Enum.reverse()
  end

  # The called method of a dispatched call with its class, such as
  # `Greeting.greet()`.
  defp called_name(called, by_id) do
    case by_id[called.parent] do
      %{type: "unit", name: class} -> class <> "." <> called.name
      _ -> called.name
    end
  end

  # A plain getter or setter (the method attribute `property`) as an
  # access of its field.
  defp state_access(%{type: "function", parent: parent, attributes: %{"property" => p}})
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
  defp class_number(%{type: "function", parent: parent}, numbers) when is_binary(parent),
    do: numbers[parent]

  defp class_number(_element, _numbers), do: nil

  # For each entry element (an HTTP endpoint, a scheduled job, …): the
  # methods that serve it, as [method number, number of the method's
  # class] and the bean that represents the class, if any.
  defp entries(elements, links, numbers, beans) do
    elements
    |> SdmapUml.Sequence.entry_points(links)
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

  # A method says how the code reads it (`label`, if more than its name)
  # and names the number of its data structure, if it has one.
  defp with_signature(json, %SdmapSdk.Element{type: "function"} = e, structures) do
    label = SdmapUml.Signature.label(e)
    json = if label != e.name, do: Map.put(json, "label", label), else: json

    case structures["method:" <> e.id] do
      nil -> json
      n -> Map.put(json, "structure", n)
    end
  end

  defp with_signature(json, _element, _structures), do: json

  # What its sequence diagram shows beside the calls of a method (see
  # `place_json/3`): `aspects` has `own`, what runs round the whole flow, and
  # `calls`, `[method, items, also, mark]` for each method it calls with any (those
  # of an "alt" are in the call itself, see `calls/8`), by number, with a mark
  # if what intercepts the method does not always let it run; `effects` has
  # `[method, effects]` for each method it calls with any. Left out where there
  # are none.
  defp with_aspects(json, %SdmapSdk.Element{type: "function"} = e, calls, ctx) do
    env = %{ctx | aspects: Activity.Aspects.with_effects(ctx.aspects, ctx.effects)}
    env = Map.put(env, :caller, e)
    called = fn calls -> calls |> Enum.map(&hd/1) |> Enum.filter(&is_integer/1) |> Enum.uniq() end

    placed =
      for n <- calls |> plain_calls() |> called.() |> Enum.sort(),
          m = ctx.by_id[ctx.ids[n]],
          place = call_place(m, nil, env, ctx.beans),
          do: [n | place]

    # Those called, and the called methods of alts without a target.
    effects =
      (Activity.flat_calls(calls) ++ unreached(calls))
      |> called.()
      |> Enum.sort()
      |> called_effects(placed, env)

    own =
      case Activity.Aspects.own(env.aspects, e.id) do
        {[:place], nil} -> nil
        place -> place_json(place, env, ctx.beans)
      end

    json = if effects == [], do: json, else: Map.put(json, "effects", effects)

    if own == nil and placed == [] do
      json
    else
      # What a call of the method does with the transaction of its caller.
      scope = Activity.Aspects.scope(env.aspects, e.id)
      begins = if scope, do: %{"transaction" => to_string(scope)}, else: %{}

      Map.put(json, "aspects", Map.merge(%{"own" => own, "calls" => placed}, begins))
    end
  end

  defp with_aspects(json, _element, _calls, _ctx), do: json

  # The effects of the methods called, by number, where they run at all.
  defp called_effects(called, placed, env) do
    never = SdmapUml.Aspects.mark(:never)

    runs =
      for [n, _items, _also, mark] <- placed,
          into: %{},
          do: {n, if(mark == never, do: :never, else: :possible)}

    for n <- called,
        effects = row_effects(env.ids[n], Map.get(runs, n, :always), env),
        effects != [],
        do: [n, effects]
  end

  defp with_entries(json, []), do: json
  defp with_entries(json, entries), do: Map.put(json, "entry", entries)

  # A method with calls also names its class, the first lifeline of its
  # sequence diagram.
  defp with_calls(json, [], _class), do: json

  defp with_calls(json, calls, class),
    do: json |> Map.put("calls", calls) |> Map.put("class", class)

  # The calls of a method for objects of classes below its own, by their
  # number, where they differ (see `calls/7`).
  defp with_calls_on(json, _element, nil, _ctx), do: json

  defp with_calls_on(json, element, on, ctx),
    do:
      Map.put(
        json,
        "calls_on",
        Map.new(on, fn {n, l} -> {n, sequence_calls(element, l, ctx)} end)
      )

  # The calls of a method after a note on each of its gaps.
  defp sequence_calls(element, calls, ctx),
    do: for(text <- SdmapUml.Gaps.texts(element), do: ["note", text]) ++ leading_calls(calls, ctx)

  # The calls as the page gets them: one of a class that no bean represents
  # has its class in the place of the bean if it leads on (see `leading/4`),
  # so that the class has a lifeline of its own.
  defp leading_calls(calls, ctx) do
    Enum.map(calls, fn
      [n, class] when is_integer(n) ->
        if is_map_key(ctx.leading, n), do: [n, class, class], else: [n, class]

      ["step", place, text, calls, mark] ->
        ["step", place, text, leading_calls(calls, ctx), mark]

      ["frame", name, parts] ->
        ["frame", name, for([text, calls] <- parts, do: [text, leading_calls(calls, ctx)])]

      ["transaction", scope, calls] ->
        ["transaction", scope, leading_calls(calls, ctx)]

      call ->
        call
    end)
  end

  # The methods, by number, from which a sequence goes on to something it
  # shows: a bean, a request or message, data that code reads or writes, or
  # code that something intercepts, also by way of other methods, or a note on
  # a gap of a method.
  defp leading(calls, calls_on, links, numbers, by_id) do
    ways =
      for {id, list} <- calls,
          list <- [list | calls_on |> Map.get(id, %{}) |> Map.values()],
          way <- ways(list),
          do: {way, numbers[id]}

    uses =
      for %{type: type, from: id} <- links,
          type in ~w(reads writes publishes requests),
          n = numbers[id],
          n != nil,
          do: n

    gaps =
      for {id, %{type: "function", attributes: %{"diagnostics" => [_ | _]}}} <- by_id,
          n = numbers[id],
          n != nil,
          do: n

    callers = Enum.group_by(ways, &elem(&1, 0), &elem(&1, 1))
    SdmapReach.Origins.leading(gaps ++ uses ++ Map.get(callers, :shown, []), callers)
  end

  # What calls lead to: the methods of classes that no bean represents, by
  # number, and `:shown` for anything that a sequence shows in any case.
  defp ways(calls) do
    Enum.flat_map(calls, fn
      nil -> []
      [n, _class] when is_integer(n) -> [n]
      # A method that the page does not show.
      [nil | _class] -> []
      ["get", _field, _class] -> []
      ["set", _field, _class] -> []
      ["alt", _called, targets | _labels] -> ways(targets)
      ["frame", _name, parts] -> parts |> in_parts() |> ways()
      ["transaction", _scope, calls] -> ways(calls)
      ["outside"] -> []
      ["note", _text] -> []
      ["ends", _text, _thrown] -> []
      ["prepare", _text] -> []
      _call -> [:shown]
    end)
  end

  defp diagram(%Box{} = box, ctx) do
    elements = elements(box.children ++ cards(box), ctx)
    # The cards of the events of lines (see `SdmapUml.Layout.Path`) follow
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
    |> with_names(names(box.children, elements, ctx), ctx)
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
        call <- named_calls(Map.get(e, "calls", [])) ++ Map.get(e, "entry", []),
        n <- call,
        is_integer(n),
        not Map.has_key?(elements, Integer.to_string(n)),
        into: %{} do
      # A method as the code reads it, as the flows label it.
      {Integer.to_string(n), SdmapUml.Signature.label(ctx.by_id[ctx.ids[n]])}
    end
  end

  # Those calls, and the methods that run where code goes on to them: how many
  # these are is no number of an element.
  defp named_calls(calls) do
    direct = calls |> Activity.flat_calls() |> Enum.reject(&match?(["proceed" | _], &1))
    direct ++ Enum.flat_map(calls, &proceeding/1)
  end

  defp proceeding(["proceed", methods, _count]), do: methods
  defp proceeding(["step", _place, _text, calls, _mark]), do: Enum.flat_map(calls, &proceeding/1)

  defp proceeding(["frame", _name, parts]),
    do: parts |> in_parts() |> Enum.flat_map(&proceeding/1)

  defp proceeding(["transaction", _scope, calls]), do: Enum.flat_map(calls, &proceeding/1)

  defp proceeding(_call), do: []

  # The methods called by alts without a target, each as a call.
  defp unreached(calls) do
    Enum.flat_map(calls, fn
      ["alt", _called, [], _labels, _places, n] -> [[n]]
      ["frame", _name, parts] -> parts |> in_parts() |> unreached()
      ["step", _place, _text, calls, _mark] -> unreached(calls)
      ["transaction", _scope, calls] -> unreached(calls)
      _call -> []
    end)
  end

  # Calls without those that are alternatives of dispatched calls.
  defp plain_calls(calls),
    do:
      Enum.flat_map(calls, fn
        ["alt" | _] -> []
        ["frame", _name, parts] -> plain_calls(in_parts(parts))
        ["step", _place, _text, calls, _mark] -> plain_calls(calls)
        ["transaction", _scope, calls] -> plain_calls(calls)
        call -> [call]
      end)

  defp in_parts(parts), do: Enum.flat_map(parts, fn [_what, calls] -> calls end)

  # The methods whose calls the flows of a bean's behaviours need: the
  # bean's own helpers (methods that are not behaviours) that its
  # behaviours call, however deep, as the page follows them.
  # Also its methods that intercept others and call any, behaviours or not:
  # the flows open them.
  defp serving(%Box{} = b, ctx) do
    own = b.element && ctx.numbers[b.element]
    items = if b.behaviours, do: Enum.map(b.behaviours.items, & &1.element), else: []
    code = Map.get(ctx.intercepting, own, []) -- items
    first = items ++ code

    Map.get(ctx.provided, ctx.hashes[b.id], []) ++
      code ++ helpers(first, own, MapSet.new(items), ctx, MapSet.new(first), [])
  end

  # The methods that intercept others and call any, by the number of the
  # bean that represents their class, sorted.
  defp intercepting(links, by_id, numbers, beans, calls) do
    ids = for %{type: "intercepts", from: id} <- links, is_map_key(calls, id), uniq: true, do: id

    ids
    |> Enum.sort()
    |> Enum.group_by(&beans[class_number(by_id[&1], numbers)])
    |> Map.delete(nil)
  end

  defp helpers([], _own, _items, _ctx, _seen, found), do: found |> Enum.reverse() |> Enum.concat()

  defp helpers(ids, own, items, ctx, seen, found) do
    next =
      for id <- ids,
          [n, _class, ^own] <- Activity.flat_calls(Map.get(ctx.calls, id, [])),
          is_integer(n),
          callee = ctx.ids[n],
          not MapSet.member?(items, callee),
          not MapSet.member?(seen, callee),
          uniq: true,
          do: callee

    helpers(next, own, items, ctx, Enum.into(next, seen), [next | found])
  end

  defp with_names(json, names, _ctx) when names == %{}, do: json

  # With the keys of those that others of the map share their name with.
  defp with_names(json, names, ctx) do
    keys =
      for {n, name} <- names, name in ctx.namesakes, into: %{} do
        {n, ctx.by_id[ctx.ids[String.to_integer(n)]].key}
      end

    json |> Map.put("names", names) |> put_if("keys", keys, keys != %{})
  end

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
    |> with_class_flows(b.element && ctx.class_flows[b.element])
    |> with_behaviours(b, ctx)
    |> with_model(b, ctx)
    |> put_if("gaps", is_map_key(ctx.gaps, b.element), 1)
  end

  # A table names the number of its data model, shown when zooming into it.
  defp with_model(json, %Box{kind: :table, element: id}, ctx) when is_binary(id) do
    case ctx.structures["table:" <> id] do
      nil -> json
      n -> Map.put(json, "model", n)
    end
  end

  defp with_model(json, _box, _ctx), do: json

  # The lines from the inner ports of a part to its beans, or from the
  # ports of a bean to the contracts beside it (see `SdmapUml.Layout.Box`),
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

  # A bean whose behaviours have activities says so: they are in
  # `f/<box>.js`, which the page loads when it draws them.
  defp with_flows(json, false), do: json
  defp with_flows(json, true), do: Map.put(json, "flows", 1)

  # A class whose methods have activities names the file that holds them
  # (`c/<digest>.js`, see `class_files/2`), from which the page opens the
  # activity of a method selected in its box.
  defp with_class_flows(json, nil), do: json
  defp with_class_flows(json, file), do: Map.put(json, "cf", file)

  # The state compartment and the behaviours of a bean (see
  # `SdmapUml.Layout.Box`): "state" is [y, height]; "behaviours" has the
  # frame round many of them ([x, y, w, h, title line]) or null, where
  # their units lie in the box ([x, y, scale]), and each one as [x, y, w,
  # h, first name line, kind, further name lines, ports]. Other boxes
  # leave the keys out.
  defp with_behaviours(json, %Box{} = b, ctx) do
    json
    |> with_state(b.state)
    |> with_behaviour_boxes(b.behaviours, ctx)
    |> with_regions(b, ctx)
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

  # The regions beside a bean (see `SdmapUml.Layout.Box`): "frame" is [x, w]
  # of the bean between them; "regions" has "left" and "right", each
  # [x, y, w, h, title, contracts] or null, the right one with its frames,
  # [x, y, w, h, title, users, number of contracts, points of the line into
  # it] each (see `t:SdmapUml.Layout.Box.group/0`); a contract as [x, y, w, h,
  # element number, name, technology, shape, category, start, deep (1, and
  # `SdmapWebmap.Activity.happens/1` more), the indexes of the behaviours that use it, back (1 for a response that
  # goes back to the caller), the file of the structure it carries (see
  # structures) or null].
  defp with_regions(json, %Box{regions: nil}, _ctx), do: json

  defp with_regions(json, %Box{regions: regions, frame: frame}, ctx) do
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
              ctx.numbers[c.element],
              c.name,
              c.technology,
              c.shape,
              c.category,
              if(c.start, do: 1, else: 0),
              if(c.deep, do: 1, else: 0) + Activity.happens(c.happens),
              c.users,
              if(c.back, do: 1, else: 0),
              c.structure && ctx.structures[c.structure]
            ]
          end
          | List.wrap(r[:groups] && [Enum.map(r.groups, &group_json/1)])
        ]
    end

    json
    |> Map.put("frame", [frame.x, frame.w])
    |> Map.put("regions", %{"left" => region.(regions.left), "right" => region.(regions.right)})
  end

  defp group_json(g) do
    points = g.line && Enum.map(g.line, &Tuple.to_list/1)
    [g.x, g.y, g.w, g.h, g.title, g.users, g.items, points]
  end

  # The ports of a behaviour on its left side: [index of the contract in the
  # left region, y] each, and a third field 1 if the contract's line runs
  # over the bus of the behaviour into one shared port.
  defp ports_json(nil), do: []

  defp ports_json(ports),
    do: for(p <- ports, do: if(p.bus, do: [p.index, p.y, 1], else: [p.index, p.y]))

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

  # A secondary delegation (see `SdmapUml.Layout.Path`) has a 1 at the end.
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

    # A contract stands beside each box that has to do with it.
    for id <- Enum.uniq(ids), n = ctx.numbers[id], n != nil, into: %{} do
      {Integer.to_string(n), element_json(id, n, ctx)}
    end
  end

  # The names that several classes, several data types or several components have.
  defp namesakes(elements) do
    names =
      for %{type: type} = e when type in ["unit", "data_type", "component"] <- elements,
          name <- Enum.uniq([e.name, SdmapUml.Build.simple_type(e.key)]),
          do: {type, name}

    for {{_type, name}, n} when n > 1 <- Enum.frequencies(names), into: MapSet.new(), do: name
  end

  defp element_json(id, n, ctx) do
    e = ctx.by_id[id]

    %{
      "type" => e.type,
      "name" => SdmapSpec.Contract.shown_name(e),
      "key" => e.key,
      "layers" => e.layers,
      "attributes" => Map.drop(e.attributes, ["diagnostics" | SdmapSpec.internal_attributes()]),
      "links" => links(ctx.links[n])
    }
    |> with_calls(
      sequence_calls(e, Map.get(ctx.calls, id, []), ctx),
      class_number(e, ctx.numbers)
    )
    |> with_calls_on(e, ctx.calls_on[id], ctx)
    |> with_signature(e, ctx.structures)
    |> with_aspects(e, Map.get(ctx.calls, id, []), ctx)
    |> with_entries(Map.get(ctx.entries, id, []))
    |> with_similar(Map.get(ctx.similar, id, []), ctx.numbers)
    |> put_if("joins", ctx.joins[id], ctx.joins[id])
    |> put_if("gaps", ctx.gaps[id], Enum.map(ctx.gaps[id] || [], &gap_json/1))
  end

  # Many places in one line are `[line, places]`.
  defp gap_json({text, places}), do: [text, places]
  defp gap_json(text), do: text

  # The numbers of the elements that have a file of their data flow
  # (`uml/e/<number>.js`), sorted.
  defp element_numbers(parts, numbers) do
    parts
    |> Enum.flat_map(&Map.keys/1)
    |> Enum.map(&numbers[&1])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The file of an element's data flow: the element itself (the page may not
  # have loaded the diagram that holds it), its producers and consumers (see
  # `SdmapWebmap.Lineage`) as `[link, entry, step]`, a `reads` item with
  # `[direct?, via]` as a fourth, and for a class that structures show its
  # number (`used_in`; see `SdmapWebmap.Structures`). Each element named is
  # `[number, label]`, the number `nil` for one the output does not show. A
  # chain is a list of `steps`, each `[name, next step, possible]` (the last
  # one without a next step; 1 if the chain only may come to it), and
  # `names` has the elements of the entries and steps: what chains share is
  # written once.
  defp element_flow(id, flow, class, ctx) do
    ref = fn other -> [ctx.numbers[other], ctx.labels[other] || label_of(ctx.by_id[other])] end
    flow = flow || %{produced: [], consumed: [], limit: nil}

    {[produced, consumed], {names, steps}} =
      Enum.map_reduce([flow.produced, flow.consumed], {%{}, %{}}, fn items, parts ->
        Enum.map_reduce(items, parts, &flow_item/2)
      end)

    %{
      "element" => element_json(id, ctx.numbers[id], ctx),
      "produced" => produced,
      "consumed" => consumed,
      "names" => Enum.map(in_order(names), ref),
      "steps" => in_order(steps),
      "limit" => flow.limit,
      "used_in" => class
    }
  end

  defp flow_item(item, {names, steps}) do
    {entry, names} = if item.entry, do: numbered(names, item.entry), else: {nil, names}

    {step, {names, steps}} =
      item.chain
      |> Enum.reverse()
      |> Enum.reduce({nil, {names, steps}}, fn {id, possible}, {next, {names, steps}} ->
        {name, names} = numbered(names, id)
        {step, steps} = numbered(steps, [name, next, if(possible, do: 1, else: 0)])
        {step, {names, steps}}
      end)

    access = if item.access, do: [[item.access.direct, item.access.via]], else: []
    {[item.link, entry, step] ++ access, {names, steps}}
  end

  # The place of a value among the distinct ones, in the order they come.
  defp numbered(known, value) do
    case known do
      %{^value => n} -> {n, known}
      _ -> {map_size(known), Map.put(known, value, map_size(known))}
    end
  end

  defp in_order(known), do: known |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))

  # Of the methods, which the files name again and again, each made once.
  defp labels(ids, by_id) do
    for id <- ids,
        %{type: "function"} = e <- [by_id[id]],
        into: %{},
        do: {id, :binary.copy(label_of(e))}
  end

  defp label_of(nil), do: "…"
  defp label_of(%SdmapSdk.Element{} = e), do: SdmapUml.Signature.label(e)

  defp generated_code?(%SdmapSdk.Element{attributes: %{"setup" => %{"kind" => "descriptors"}}}),
    do: true

  defp generated_code?(_element), do: false

  # The elements that generated code hides without standing for them
  # itself: the nested classes and members of its classes.
  defp unlisted(shadows, links, by_id) do
    represented = for %{type: "represents", to: to} <- links, into: MapSet.new(), do: to

    for {id, by} <- shadows,
        generated_code?(by_id[by]),
        not MapSet.member?(represented, id),
        into: MapSet.new(),
        do: id
  end

  # The shown elements in the order of their names: [name, type, key, path,
  # member?], with each distinct path of box files listed once, their
  # `numbers`, those of the `unlisted` ones (see `unlisted/3`), and what the
  # `roots` are called by their box files.
  defp search(by_id, entries, numbers, locations, unlisted) do
    paths = entries |> Enum.map(&elem(locations[&1], 0)) |> Enum.uniq()
    path_index = paths |> Enum.with_index() |> Map.new()

    %{
      "paths" => paths,
      "numbers" => Enum.map(entries, &numbers[&1]),
      "entries" =>
        for id <- entries do
          e = by_id[id]
          {path, member} = locations[id]
          [SdmapSpec.Contract.shown_name(e), e.type, e.key, path_index[path], member]
        end,
      "unlisted" => for(id <- entries, MapSet.member?(unlisted, id), do: numbers[id]),
      "roots" =>
        root_names(for id <- entries, {[file], 0} <- [locations[id]], do: {file, by_id[id]})
    }
  end

  # A root is called by its name, with its source if another root has the
  # same name (such as an archive and that of its sources).
  defp root_names(roots) do
    names = Enum.frequencies_by(roots, fn {_file, e} -> e.name end)

    for {file, e} <- roots, into: %{} do
      {file, if(names[e.name] > 1, do: "#{e.name} from #{e.source}", else: e.name)}
    end
  end
end
