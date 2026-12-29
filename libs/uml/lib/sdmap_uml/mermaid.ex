# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Mermaid do
  @moduledoc """
  [Mermaid](https://mermaid.js.org) text of the UML diagrams.

  Every node with children has a diagram of what is inside it:

    * a `classDiagram` when its children are classes, interfaces and
      tables (a class diagram per Java package, the tables of a database);
    * a `flowchart` otherwise, with each child that has children of its own
      drawn as a subgraph of them. Mermaid has no component or package
      diagrams, so this is an approximation, and the text says so in a
      comment. The interfaces of a component are circles ("provides …",
      "requires …") linked to the node that holds their content.

  A class, interface or table that appears only as a box in a flowchart
  (such as the HTTP API or the configuration keys of a component) has a
  `classDiagram` of its own, so that every member is shown somewhere.

  ## Untrusted text

  Names come from the analyzed software and are untrusted. All of them are
  written as Mermaid entity codes (`#123;`) except ASCII letters, digits
  and a few harmless punctuation characters, so no name can end a label, start a
  directive (`%%{init: …}%%`), add a `click` handler or change how Mermaid
  reads a line. Control characters become spaces and invalid UTF-8 the
  replacement character. Mermaid ids are generated (`n0`, `n1`, …).
  """

  alias SdmapUml.{Edge, Member, Names, Node}

  @type diagram_type :: :class_diagram | :flowchart

  @type diagram :: %{
          node: String.t(),
          path: [String.t()],
          type: diagram_type(),
          text: String.t()
        }

  @class_like [:class, :interface, :table]
  @max_text 50_000

  @doc "The longest text in bytes that Mermaid draws unless it is told otherwise."
  @spec max_text() :: pos_integer()
  def max_text, do: @max_text

  @doc """
  All diagrams of the given root nodes, in depth-first order of the nodes.

  `node` is the id of the node the diagram shows the inside of, `path`
  the names of the nodes from the root down to it.
  """
  @spec diagrams([Node.t()]) :: [diagram()]
  def diagrams(roots) do
    Enum.flat_map(roots, &collect(&1, [], nil))
  end

  defp collect(node, path, parent_type) do
    path = path ++ [node.name]

    case type(node) do
      nil ->
        if node.kind in @class_like and parent_type == :flowchart and members?(node),
          do: [%{node: node.id, path: path, type: :class_diagram, text: diagram(node)}],
          else: []

      type ->
        here = %{node: node.id, path: path, type: type, text: diagram(node)}
        [here | Enum.flat_map(node.children, &collect(&1, path, type))]
    end
  end

  defp members?(node),
    do:
      node.contracts != [] or node.attributes != [] or node.operations != [] or
        node.sections != []

  @doc """
  The type of diagram that shows the inside of a node, or `nil` for a node
  without children.
  """
  @spec type(Node.t()) :: diagram_type() | nil
  def type(%Node{children: []}), do: nil

  def type(%Node{children: children}) do
    if Enum.all?(children, &(&1.kind in @class_like and &1.children == [])),
      do: :class_diagram,
      else: :flowchart
  end

  @doc """
  The Mermaid text of the diagram inside a node, or of a class, interface
  or table on its own if it has no children.
  """
  @spec diagram(Node.t()) :: String.t()
  def diagram(node) do
    lines =
      case type(node) do
        :class_diagram -> class_diagram(node.children, node.edges)
        :flowchart -> flowchart(node)
        nil -> class_diagram([node], [])
      end

    Enum.join(lines, "\n") <> "\n"
  end

  ## Class diagrams

  defp class_diagram(nodes, edges) do
    ids = ids(nodes)

    ["classDiagram"] ++
      Enum.flat_map(nodes, &class_lines(&1, ids)) ++
      Enum.map(edges, &class_edge(&1, ids))
  end

  defp class_lines(node, ids) do
    head = "  class #{ids[node.id]}[\"#{label(node.name)}\"]"

    stereotypes =
      case node.stereotypes ++ if(node.abstract, do: ["abstract"], else: []) do
        [] -> []
        list -> ["    <<#{Enum.map_join(list, ", ", &escape/1)}>>"]
      end

    body =
      stereotypes ++
        Enum.map(node.contracts, &("    " <> attribute(&1))) ++
        Enum.map(node.attributes, &("    " <> attribute(&1))) ++
        Enum.map(node.operations, &("    " <> operation(&1))) ++
        section_lines(node.sections)

    if body == [], do: [head], else: [head <> " {"] ++ body ++ ["  }"]
  end

  # Mermaid has no named compartments: each member of a section names the
  # section as a property, such as `«kafka» orders {publish}`.
  defp section_lines(sections) do
    for {title, members} <- sections, m <- members do
      "    " <> attribute(%{m | properties: m.properties ++ [title]})
    end
  end

  defp attribute(%Member{} = m) do
    visibility(m) <>
      stereotyped_name(m) <>
      if(m.type, do: " : " <> escape(m.type), else: "") <>
      properties(m) <> if(m.static, do: "$", else: "")
  end

  defp operation(%Member{} = m) do
    visibility(m) <>
      stereotyped_name(m) <>
      "(" <>
      (m.parameters |> List.wrap() |> Enum.map_join(", ", &escape/1)) <>
      ")" <>
      if(m.type, do: " " <> escape(m.type), else: "") <>
      properties(m) <> if(m.static, do: "$", else: "")
  end

  defp stereotyped_name(%Member{stereotypes: []} = m), do: escape_member_start(m, m.name)

  defp stereotyped_name(%Member{stereotypes: list} = m),
    do: escape("«" <> Enum.join(list, ", ") <> "» ") <> escape(m.name)

  defp visibility(%Member{visibility: nil}), do: ""
  defp visibility(%Member{visibility: v}), do: v

  # Without a visibility, a leading + - # ~ would be read as one.
  defp escape_member_start(%Member{visibility: nil}, <<c, rest::binary>>) when c in ~c"+-#~",
    do: "##{c};" <> escape(rest)

  defp escape_member_start(_member, text), do: escape(text)

  defp properties(%Member{properties: []}), do: ""

  defp properties(%Member{properties: list}),
    do: " " <> escape("{" <> Enum.join(list, "; ") <> "}")

  defp class_edge(%Edge{} = e, ids) do
    arrow =
      case e.kind do
        :generalization -> "--|>"
        :realization -> "..|>"
        kind when kind in [:dependency, :event] -> "..>"
        :nesting -> "-->"
      end

    label =
      case edge_label(e) do
        "" -> ""
        text -> " : " <> escape(text)
      end

    "  #{ids[e.from]} #{arrow} #{ids[e.to]}" <> label
  end

  defp edge_label(%Edge{} = e) do
    base =
      case e.kind do
        :nesting -> ["nested in"]
        :event -> Enum.map(e.labels, &("event " <> &1))
        _ -> e.labels
      end

    text = Enum.join(base, ", ")
    if e.heuristic, do: String.trim_leading(text <> " (heuristic)"), else: text
  end

  ## Flowcharts

  defp flowchart(node) do
    nodes = node.children
    inner = Enum.flat_map(nodes, & &1.children)
    ids = ids(nodes ++ inner)
    edges = node.edges ++ Enum.flat_map(nodes, & &1.edges)

    [
      "%% Mermaid has no component or package diagrams: approximated as a flowchart.",
      "flowchart TB"
    ] ++
      Enum.flat_map(nodes, &flow_node(&1, ids)) ++
      Enum.map(edges, &flow_edge(&1, ids)) ++
      interfaces(node, ids)
  end

  # The interfaces of a component as circles, linked to the node that
  # holds their content: "provides" for a ball, "requires" for a socket.
  defp interfaces(%Node{kind: :component, children: children}, ids) do
    children
    |> Enum.filter(& &1.port)
    |> Enum.with_index()
    |> Enum.map(fn {child, i} ->
      word = if child.port == :provided, do: "provides", else: "requires"

      count =
        if child.children == [],
          do:
            length(child.attributes) + length(child.operations) +
              length(SdmapUml.Node.section_members(child)),
          else: length(child.children)

      "  i#{i}((\"#{escape("#{word} #{child.name} (#{count})")}\")) --- #{ids[child.id]}"
    end)
  end

  defp interfaces(_node, _ids), do: []

  defp flow_node(%Node{children: []} = node, ids),
    do: ["  #{ids[node.id]}[\"#{flow_label(node)}\"]"]

  defp flow_node(node, ids) do
    ["  subgraph #{ids[node.id]}[\"#{flow_label(node)}\"]"] ++
      Enum.map(node.children, &"    #{ids[&1.id]}[\"#{flow_label(&1)}\"]") ++
      ["  end"]
  end

  defp flow_label(node) do
    stereotypes = stereotypes(node)

    case stereotypes do
      [] -> label(node.name)
      list -> escape("«" <> Enum.join(list, ", ") <> "»") <> "<br/>" <> escape(node.name)
    end
  end

  defp stereotypes(%Node{kind: :component, stereotypes: []}), do: ["component"]
  defp stereotypes(node), do: node.stereotypes

  defp flow_edge(%Edge{} = e, ids) do
    arrow =
      case e.kind do
        kind when kind in [:generalization, :nesting] -> "-->"
        _ -> "-.->"
      end

    label =
      case {e.kind, edge_label(e)} do
        {:generalization, text} -> join_label("extends", text)
        {:realization, text} -> join_label("realizes", text)
        {_, text} -> text
      end

    case label do
      "" -> "  #{ids[e.from]} #{arrow} #{ids[e.to]}"
      text -> "  #{ids[e.from]} #{arrow}|\"#{escape(text)}\"| #{ids[e.to]}"
    end
  end

  defp join_label(word, ""), do: word
  defp join_label(word, text), do: word <> " " <> text

  ## Structures

  @doc """
  The `classDiagram` of a data structure (see `SdmapUml.Structure`): its
  boxes as classes `s0`, `s1`, … in their order, the root first, with
  stereotype and members (the result of a method as `→ result`), then
  the associations with multiplicity and role and the generalizations; a
  note says how many classes were left out: those that `structure` leaves
  out, and the last ones if the text were longer than `max_text/0`.
  """
  @spec structure(SdmapUml.Structure.t()) :: String.t()
  def structure(%SdmapUml.Structure{nodes: nodes} = structure) do
    nodes =
      Names.apart(nodes, &[&1.name | List.wrap(&1.whole)], fn n, name -> %{n | name: name} end)

    structure(%{structure | nodes: nodes}, length(nodes), 0)
  end

  defp structure(structure, count, cut) do
    text = structure_text(structure, cut)
    size = byte_size(text)

    if size > @max_text and count > 1 do
      keep = max(min(div(count * @max_text, size), count - 1), 1)
      nodes = Enum.take(structure.nodes, keep)
      kept = MapSet.new(nodes, & &1.id)
      edges = Enum.filter(structure.edges, &(&1.from in kept and &1.to in kept))
      structure(%{structure | nodes: nodes, edges: edges}, keep, cut + count - keep)
    else
      text
    end
  end

  defp structure_text(structure, cut) do
    ids =
      structure.nodes |> Enum.with_index() |> Map.new(fn {node, i} -> {node.id, "s#{i}"} end)

    # Those that the omitted ones lead to are not counted.
    least = if structure.omitted > 0, do: "at least ", else: ""
    left = structure.omitted + cut
    more = if left > 0, do: ["  note \"#{least}#{left} more classes not shown\""], else: []

    lines =
      ["classDiagram", "  direction TB"] ++
        Enum.flat_map(structure.nodes, &structure_box(&1, ids)) ++
        Enum.map(structure.edges, &structure_edge(&1, ids)) ++ more

    Enum.join(lines, "\n") <> "\n"
  end

  defp structure_box(node, ids) do
    head = "  class #{ids[node.id]}[\"#{label(node.name)}\"]"
    stereotype = if node.stereotype, do: ["    <<#{escape(node.stereotype)}>>"], else: []
    body = stereotype ++ Enum.map(node.members, &("    " <> structure_member(&1)))
    if body == [], do: [head], else: [head <> " {"] ++ body ++ ["  }"]
  end

  defp structure_member(%{result: true, type: type}), do: escape("→ result") <> type_text(type)

  defp structure_member(%{visibility: nil, name: name, type: type}),
    do: escape_member_start(%Member{name: name}, name) <> type_text(type)

  defp structure_member(%{visibility: v, name: name, type: type}),
    do: v <> escape(name) <> type_text(type)

  defp type_text(nil), do: ""
  defp type_text(type), do: " : " <> escape(type)

  defp structure_edge(%{kind: :generalization} = e, ids),
    do: "  #{ids[e.from]} --|> #{ids[e.to]}"

  defp structure_edge(e, ids) do
    role = if e.role, do: " : " <> escape(e.role), else: ""
    # Multiplicities are a fixed set (see SdmapUml.Structure), written as they are.
    "  #{ids[e.from]} --> \"#{e.multiplicity}\" #{ids[e.to]}" <> role
  end

  ## Ids and escaping

  # Mermaid does not accept an empty label.
  defp label(""), do: " "
  defp label(text), do: escape(text)

  defp ids(nodes) do
    nodes |> Enum.with_index() |> Map.new(fn {node, i} -> {node.id, "n#{i}"} end)
  end

  @doc """
  Text as Mermaid entity codes, except ASCII letters, digits, space,
  `_ . , : = / @ ' -` and the guillemets `« »` of stereotypes.

      iex> SdmapUml.Mermaid.escape("a%%{init}%%")
      "a#37;#37;#123;init#125;#37;#37;"

      iex> SdmapUml.Mermaid.escape("Größe")
      "Gr#246;#223;e"
  """
  @spec escape(String.t()) :: String.t()
  def escape(text), do: text |> escape([]) |> IO.iodata_to_binary()

  @doc ~S"""
  `escape/1` for the label of a frame in a sequence diagram (`alt`, `else`,
  `opt`), which Mermaid wraps to the width of the frame. It breaks a long
  word at any character, also inside an entity code, which then shows as
  garbage. So the characters that such labels often have in long words, and
  that mean nothing to Mermaid there, are written as they are.

      iex> SdmapUml.Mermaid.escape_wrapped("Api.run(byte[]): A λ:12; <b>")
      "Api.run(byte[]): A λ:12#59; #60;b#62;"
  """
  @spec escape_wrapped(String.t()) :: String.t()
  def escape_wrapped(text) do
    text
    |> escape()
    |> String.replace(["#40;", "#41;", "#91;", "#93;", "#955;"], fn "#" <> code ->
      {c, ";"} = Integer.parse(code)
      <<c::utf8>>
    end)
  end

  @doc """
  `escape/1` for a note, whose text may have lines.

      iex> SdmapUml.Mermaid.escape_lines("one:\\n· two")
      "one:<br/>#183; two"
  """
  @spec escape_lines(String.t()) :: String.t()
  def escape_lines(text), do: text |> String.split("\n") |> Enum.map_join("<br/>", &escape/1)

  defp escape(<<>>, acc), do: Enum.reverse(acc)

  defp escape(<<c::utf8, rest::binary>>, acc) do
    escape(rest, [char(c) | acc])
  end

  defp escape(<<_invalid, rest::binary>>, acc), do: escape(rest, ["#65533;" | acc])

  defp char(c) when c in ?a..?z or c in ?A..?Z or c in ?0..?9, do: <<c>>
  defp char(c) when c in ~c" _.,:=/@'-", do: <<c>>
  defp char(c) when c in [?«, ?»], do: <<c::utf8>>
  defp char(c) when c < 32 or c == 127, do: " "
  defp char(c), do: "##{c};"
end
