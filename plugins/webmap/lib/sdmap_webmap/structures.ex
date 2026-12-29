# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Structures do
  @moduledoc """
  The class diagrams of the page (`SdmapUml.Structure`, `SdmapUml.DataModel`),
  with each class written once: the page puts a diagram together from the
  numbers of its classes (`SDMAP_STRUCTURES.whole` in `uml-structure.js`).

    * `uml/s/<n>.js`: some of the diagrams by their numbers, each `[title,
      root]`: its title and its first box, the number of a class or a box of
      its own. The page finds the other classes itself
      (`SDMAP_STRUCTURES.found`), so that what is written for a diagram does not grow with its classes. A table's data model names
      its boxes and lines instead, as `[title, more, boxes, model]`: how many
      classes that it refers to were left out, its boxes, the root first and
      the nearest to it before the others, and `model` as
      `%{"edges", "sides", "maps", "chains"}`.
    * `uml/k/<n>.js`: some of the classes and tables by their numbers, each a
      box.
    * `uml/refs.js`: for each class, by its number, the numbers of those it
      refers to, in order, and the most boxes of a diagram.
    * `uml/used.js`: what shows classes, for the page to find where one is
      used: each method and data type as the number of its element, its label
      and the numbers of the classes it refers to.

  A box is `[stereotype, name, members, number, lines]`: each member as its
  text with visibility, `number` that of the box's element, or `nil`, and
  `lines` what it refers to, as `[class]` for its super class and
  `[class, member, label]` for an association, with the number of the class
  and the index of the member. Behind them comes the whole name if other
  classes of the map have its name, too: the page tells those of one diagram
  apart by it.

  The lines of a data model are `[from, to, kind, member, label]` with
  the indices of the boxes, and a 1 at the end if the line points the other
  way. Its `sides` are how many of the boxes are tables and 1 if they are of
  a graph, `maps` the pairs `[class, table]`, and `chains`, if any, each the
  members that stand for the same data, as `[box, member]`, which the page
  highlights together.

  The numbers come from the ids (`SdmapWebmap.Numbers`); number `n` is in the
  file `n` div #{SdmapWebmap.Numbers.per_file()}.
  """

  alias SdmapReach.Origins
  alias SdmapUml.{DataModel, Signature, Structure}
  alias SdmapWebmap.Numbers

  # About how many classes a file holds: this many, or down to half of it.
  @classes_in_file 128

  @typedoc """
  What the diagrams read: the resolver with the parts of all classes, the
  classes that each of them refers to (`refs/1`), the
  data models, the elements by id, the numbers of the elements shown, and the
  names that several classes have.
  """
  @type env :: %{
          resolve: Structure.resolver(),
          refs: %{String.t() => [String.t()]},
          data_models: DataModel.index(),
          by_id: %{String.t() => SdmapSdk.Element.t()},
          numbers: %{String.t() => non_neg_integer()},
          namesakes: MapSet.t(String.t())
        }

  @typedoc """
  A diagram whose boxes still name their classes by id, with the box of its
  table, if it is a data model.
  """
  @type diagram :: %{json: list(), table: list() | nil}

  @typedoc """
  What shows classes (`users`): the ids of methods and data types, sorted,
  each with those of the classes it refers to; and all that these lead to
  (`classes`).
  """
  @type used :: %{users: [{String.t(), [String.t()]}], classes: %{String.t() => true}}

  @doc "The ids of the classes that each class refers to, in order, from the parts of all."
  @spec refs(%{String.t() => Structure.part()}) :: %{String.t() => [String.t()]}
  def refs(parts), do: Map.new(parts, fn {id, part} -> {id, targets(part)} end)

  defp targets({_node, targets}), do: targets |> Enum.map(fn {e, _} -> e.id end) |> Enum.uniq()

  @doc """
  The diagram that a key names: a table's data model (`table:` and its id),
  the parameters of a method (`method:` and its id), else the structure of a
  data type or class; `nil` for a key that names none.
  """
  @spec diagram(String.t(), env()) :: diagram() | nil
  def diagram("table:" <> id, env) do
    with %Structure{} = s <- DataModel.of(id, env.data_models),
         do: model(s, SdmapSpec.Contract.shown_name(env.by_id[id]), env)
  end

  def diagram("method:" <> id, env) do
    with %SdmapSdk.Element{type: "function"} = m <- env.by_id[id],
         {node, targets} <- Structure.root(m, env.resolve) do
      root = box(node, Enum.map(targets, &elem(&1, 1)), env)
      %{json: [node.name, root], table: nil}
    else
      _ -> nil
    end
  end

  def diagram(key, env) do
    with %SdmapSdk.Element{} = e <- env.resolve.({:key, key}),
         {node, _targets} <- Structure.root(e, env.resolve) do
      %{json: [e.name, {:class, node.id}], table: nil}
    else
      _ -> nil
    end
  end

  # Tables that are not shown have no diagram that brings their box, and a
  # projection stands for a class with other members than its own box has.
  defp model(%{sides: {tables, kind}} = s, title, env) do
    index = s.nodes |> Enum.with_index() |> Map.new(fn {n, i} -> {n.id, i} end)
    nodes = Map.new(s.nodes, &{&1.id, &1})

    boxes =
      for {n, i} <- Enum.with_index(s.nodes) do
        if shared?(n, i < tables, env), do: {:class, n.id}, else: box(n, [], env)
      end

    model = %{
      "edges" => for(e <- s.edges, do: edge(e, nodes[e.from], index)),
      "sides" => [tables, if(kind == :graph, do: 1, else: 0)],
      "maps" => for({class, table} <- s.maps, do: [index[class], index[table]])
    }

    chains = for chain <- s.chains, do: for({id, m} <- chain, do: [index[id], m])
    model = if chains == [], do: model, else: Map.put(model, "chains", chains)
    # Written at once: the lines take several times as much memory as text.
    model = {:json, SdmapSpec.CanonicalJson.encode!(model)}
    %{json: [title, s.omitted, boxes, model], table: box(hd(s.nodes), [], env)}
  end

  defp shared?(table, true, env), do: env.numbers[table.id] != nil
  defp shared?(class, false, env), do: match?({^class, _}, env.resolve.({:part, class.id}))

  defp box(node, edges, env) do
    lines =
      for e <- edges do
        if e.kind == :association,
          do: [{:class, e.to}, member(node, e), label(e)],
          else: [{:class, e.to}]
      end

    members = Enum.map(node.members, &Structure.member_text/1)
    box = [node.stereotype, node.name, members, node.element && env.numbers[node.element], lines]
    if node.whole && node.name in env.namesakes, do: box ++ [node.whole], else: box
  end

  defp edge(e, from, index) do
    association? = e.kind == :association

    [
      index[e.from],
      index[e.to],
      Atom.to_string(e.kind),
      if(association?, do: member(from, e)),
      if(association?, do: label(e))
      | if(e[:reverse], do: [1], else: [])
    ]
  end

  defp member(node, edge), do: Enum.find_index(node.members, &(role(&1) == edge.role))
  defp role(%{result: true}), do: "result"
  defp role(%{name: name}), do: name
  defp label(edge), do: "#{edge.role} #{edge.multiplicity}"

  @doc """
  What shows classes: the methods among `diagrams`, each with its key, and the
  data types shown.
  """
  @spec used([{String.t(), diagram()}], env()) :: used()
  def used(diagrams, env) do
    methods = for {"method:" <> id, %{json: [_, root]}} <- diagrams, do: {id, lines(root)}

    types =
      for {id, _} <- env.numbers,
          match?(%{type: "data_type"}, env.by_id[id]),
          targets = env.refs[id],
          targets != [],
          do: {id, targets}

    users = Enum.sort(methods ++ types)
    %{users: users, classes: users |> Enum.flat_map(&elem(&1, 1)) |> Origins.leading(env.refs)}
  end

  defp lines([_, _, _, _, lines]), do: for([{:class, id} | _] <- lines, uniq: true, do: id)

  @doc """
  The files of diagrams, each with its number (`numbered`), and of what is
  `used`, as `{path, function, arguments}`, and the numbers of the classes by
  their ids. An argument is a value, `{:json, written}` for one that is written
  already, `{:list, arguments}`, or `{:items, pairs}` of a number and an
  argument each. `map` makes a list from another one, item by item.
  """
  @spec files(
          [{non_neg_integer(), diagram()}],
          used(),
          env(),
          ([term()], (term(), env() -> term()) -> [term()])
        ) ::
          {[{String.t(), String.t(), [term()]}], %{String.t() => non_neg_integer()}}
  def files(numbered, used, env, map) do
    diagrams = Enum.map(numbered, &elem(&1, 1))

    tables =
      for %{json: [_, _, [{:class, id} | _], _], table: t} <- diagrams, into: %{}, do: {id, t}

    named = for %{json: [_, _, boxes, _]} <- diagrams, {:class, id} <- boxes, do: id

    roots =
      Enum.flat_map(diagrams, fn
        %{json: [_, {:class, id}]} -> [id]
        %{json: [_, root]} -> lines(root)
        _model -> []
      end)

    classes =
      (named ++ Map.keys(used.classes) ++ Map.keys(Origins.leading(roots, env.refs)))
      |> Enum.uniq()
      |> Enum.sort_by(&{env.by_id[&1].key, &1})

    numbers = Numbers.of(classes, Numbers.range(div(length(classes), @classes_in_file)))

    boxes =
      map.(classes, fn id, env ->
        with nil <- tables[id] do
          {node, targets} = env.resolve.({:part, id})
          box(node, Enum.map(targets, &elem(&1, 1)), env)
        end
      end)

    in_numbers = fn ids -> for id <- ids, n = numbers[id], do: n end
    refs = for id <- classes, do: {numbers[id], env.refs |> Map.get(id, []) |> in_numbers.()}
    boxes = for {id, box} <- Enum.zip(classes, boxes), do: {numbers[id], numbered(box, numbers)}
    diagrams = for {n, %{json: json}} <- numbered, do: {n, numbered(json, numbers)}

    users =
      for {id, ids} <- used.users,
          do: [env.numbers[id], Signature.label(env.by_id[id]), in_numbers.(ids)]

    files =
      in_files("k", "classes", boxes) ++
        in_files("s", "structures", diagrams) ++
        for {name, args} <- [
              {"refs", [{:items, Enum.sort(refs)}, Structure.max_nodes()]},
              {"used", [users]}
            ],
            classes != [],
            do: {"uml/#{name}.js", name, args}

    {files, numbers}
  end

  # No diagram shows a class without a number, so none has the line to it.
  defp numbered([stereotype, name, members, number, lines | whole], numbers)
       when is_list(members) do
    lines = for [{:class, id} | rest] <- lines, n = numbers[id], do: [n | rest]
    [stereotype, name, members, number, lines | whole]
  end

  defp numbered([title, root], numbers), do: [title, numbered(root, numbers)]

  defp numbered([title, more, boxes, model], numbers),
    do: {:list, [title, more, Enum.map(boxes, &numbered(&1, numbers)), model]}

  defp numbered({:class, id}, numbers), do: numbers[id]

  defp in_files(folder, function, items) do
    for {file, items} <-
          items |> Enum.sort() |> Enum.group_by(&div(elem(&1, 0), Numbers.per_file())),
        do: {"uml/#{folder}/#{file}.js", function, [file, {:items, items}]}
  end
end
