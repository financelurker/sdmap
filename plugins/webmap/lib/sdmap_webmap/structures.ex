# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Structures do
  @moduledoc """
  The class diagrams of the page (`SdmapUml.Structure`, `SdmapUml.DataModel`),
  with each class written once: a diagram names its boxes by their numbers,
  and the page puts it together (`SDMAP_STRUCTURES.whole` in
  `uml-structure.js`).

    * `uml/s/<n>.js`: #{256} diagrams, each `[title, more, boxes]`: its title,
      how many classes that it refers to were left out, and its boxes, the root
      first and the nearest to it before the others, each the
      number of a class or a box of its own. A diagram has the lines of its
      boxes to boxes in it. A table's data model names its lines
      instead, as `[title, more, boxes, model]`, with `model` as
      `%{"edges", "sides", "maps", "chains"}`.
    * `uml/k/<n>.js`: #{256} classes and tables, each a box.

  A box is `[stereotype, name, members, number, lines]`: each member as its
  text with visibility, `number` that of the box's element, or `nil`, and
  `lines` what it refers to, as `[class]` for its super class and
  `[class, member, label]` for an association, with the number of the class
  and the index of the member.

  The lines of a data model are `[from, to, kind, member, label]` with
  the indices of the boxes, and a 1 at the end if the line points the other
  way. Its `sides` are how many of the boxes are tables and 1 if they are of
  a graph, `maps` the pairs `[class, table]`, and `chains`, if any, each the
  members that stand for the same data, as `[box, member]`, which the page
  highlights together.

  Diagrams and classes are numbered from 1; number `n` is the item `n` modulo
  #{256} of the file `n` div #{256}.
  """

  alias SdmapUml.{DataModel, Structure}

  @per_file 256

  @typedoc """
  What the diagrams read: the resolver with the parts of all classes, the
  data models, the elements by id, and the numbers of the elements shown.
  """
  @type env :: %{
          resolve: Structure.resolver(),
          data_models: DataModel.index(),
          by_id: %{String.t() => SdmapSdk.Element.t()},
          numbers: %{String.t() => non_neg_integer()}
        }

  @typedoc """
  A diagram whose boxes still name their classes by id, and the ids of the
  elements it shows.
  """
  @type diagram :: %{json: list(), elements: [String.t()], table: list() | nil}

  @doc """
  The diagram that a key names: a table's data model (`table:` and its id),
  the parameters of a method (`method:` and its id), else the structure of a
  data type or class; `nil` for a key that names none.
  """
  @spec diagram(String.t(), env()) :: diagram() | nil
  def diagram("table:" <> id, env) do
    with %Structure{} = s <- DataModel.of(id, env.data_models),
         do: model(s, env.by_id[id].name, env)
  end

  def diagram("method:" <> id, env) do
    with %SdmapSdk.Element{type: "function"} = m <- env.by_id[id],
         %Structure{} = s <- Structure.of(m, env.resolve) do
      plain(s, m.name |> String.split("(", parts: 2) |> hd(), env)
    else
      _ -> nil
    end
  end

  def diagram(key, env) do
    with %SdmapSdk.Element{} = e <- env.resolve.({:key, key}),
         %Structure{} = s <- Structure.of(e, env.resolve) do
      plain(s, e.name, env)
    else
      _ -> nil
    end
  end

  # Only the parameters of a method, the root, are no class.
  defp plain(s, title, env) do
    boxes =
      for n <- s.nodes do
        if n.id == n.element,
          do: {:class, n.id},
          else: box(n, Enum.filter(s.edges, &(&1.from == n.id)), env)
      end

    made(s, [title, s.omitted, boxes], nil)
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
    made(s, [title, s.omitted, boxes, model], box(hd(s.nodes), [], env))
  end

  defp shared?(table, true, env), do: env.numbers[table.id] != nil
  defp shared?(class, false, env), do: match?({^class, _}, env.resolve.({:part, class.id}))

  defp made(s, json, table),
    do: %{
      json: json,
      table: table,
      elements: for(%{element: id} when id != nil <- s.nodes, do: id)
    }

  defp box(node, edges, env) do
    lines =
      for e <- edges do
        if e.kind == :association,
          do: [{:class, e.to}, member(node, e), label(e)],
          else: [{:class, e.to}]
      end

    members = Enum.map(node.members, &Structure.member_text/1)
    [node.stereotype, node.name, members, node.element && env.numbers[node.element], lines]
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
  The files of `diagrams` (in the order of their numbers), as `{path,
  function, arguments}`: those of the diagrams and those of the classes in
  them. `map` makes a list from another one, item by item.
  """
  @spec files([diagram()], env(), ([term()], (term(), env() -> term()) -> [term()])) ::
          [{String.t(), String.t(), [term()]}]
  def files(diagrams, env, map) do
    tables =
      for %{json: [_, _, [{:class, id} | _], _], table: t} <- diagrams, into: %{}, do: {id, t}

    classes =
      for(%{json: [_, _, boxes | _]} <- diagrams, {:class, id} <- boxes, uniq: true, do: id)
      |> Enum.sort_by(&{env.by_id[&1].key, &1})

    numbers = classes |> Enum.with_index(1) |> Map.new()

    boxes =
      map.(classes, fn id, env ->
        with nil <- tables[id] do
          {node, targets} = env.resolve.({:part, id})
          box(node, Enum.map(targets, &elem(&1, 1)), env)
        end
      end)

    in_files("k", "classes", Enum.map(boxes, &numbered(&1, numbers))) ++
      in_files("s", "structures", Enum.map(diagrams, &numbered(&1.json, numbers)))
  end

  # No diagram shows a class without a number, so none has the line to it.
  defp numbered([stereotype, name, members, number, lines], numbers) when is_list(members) do
    lines = for [{:class, id} | rest] <- lines, n = numbers[id], do: [n | rest]
    [stereotype, name, members, number, lines]
  end

  defp numbered([title, more, boxes | model], numbers) do
    boxes =
      for b <- boxes do
        case b do
          {:class, id} -> numbers[id]
          own -> numbered(own, numbers)
        end
      end

    [title, more, boxes | model]
  end

  defp in_files(folder, function, items) do
    for {chunk, n} <- [0 | items] |> Enum.chunk_every(@per_file) |> Enum.with_index(),
        items != [],
        do: {"uml/#{folder}/#{n}.js", function, [n, chunk]}
  end
end
