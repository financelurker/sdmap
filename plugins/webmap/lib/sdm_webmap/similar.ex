# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.Similar do
  @moduledoc """
  Other views of a data structure (a class, a table or a protobuf message)
  in the UML view: levels of its box (see `SdmUml.Node`), drawn in the
  box's own rectangle in place of its fields, as the lower levels of a
  Spring bean are.

    * `similar ≈`: "compare all", a table with a column per structure:
      the structure itself, then the structures that facts join to it
      (`maps`, `copies` and `represents` links), then those that the map's
      inferences of kind `similar` estimate, the highest value first, with
      their value as `~ 0.83` in the column head; a row per field of the
      structure, in its order, each partner's paired field beside it with
      the pair's value, then the partners' fields that pair with none.
    * `family`: the map's family (inference of kind `family`) with the
      highest value that holds the structure, as a matrix: a column per
      structure, the structure itself first, a row per meaning, `–` where
      a structure has no field for it.

  `cards/1` gives the facts that the page shows beside a selected box of
  such a structure, one card per level, in the order of the levels (see
  "Preview cards" in the web map's README): the number of fields; the
  partners, proven ones and estimated ones with `~ 0.83`; the family with
  its value, its size and its findings (a meaning that a structure lacks,
  or whose type differs in kind from the others', such as `double` where
  the others have a decimal type).

  The box's own level is then named `fields`. Without inferences, boxes
  get no levels: a structure that facts alone join to others keeps its
  box as it is, since the side panel lists those.

  Cells are padded to their column's width (the UML view draws text in a
  monospaced font and keeps spaces). Names and fields are cut at #{17}
  characters, before their value, so that a table of #{3} columns fits a
  box of 80 characters. Further partners or
  family members are named in a last line, `+ 2 more: …`.
  """

  alias SdmSdk.Element
  alias SdmUml.{Member, Node}

  @same_data ~w(maps copies represents)
  @structures ~w(class dataset data_type)
  @max_cell 17
  @max_columns 3
  @max_rows 60

  @doc "The levels of each structure that has estimates, by element id."
  @spec levels(SdmSdk.Output.Input.t()) :: %{String.t() => [Node.level()]}
  def levels(%{inferences: []}), do: %{}

  def levels(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    estimated =
      for %{kind: kind, elements: ids} <- input.inferences,
          kind in ["similar", "family"],
          id <- ids,
          into: MapSet.new(),
          do: id

    for id <- Enum.sort(estimated),
        e = by_id[id],
        e != nil and e.type in @structures,
        levels = element_levels(e, by_id, input),
        levels != [],
        into: %{},
        do: {id, levels}
  end

  @doc """
  The node tree with the levels added to the nodes of the structures,
  which become `fields` on their own level. Nodes that already have
  levels (such as beans) keep them as they are.
  """
  @spec add([Node.t()], %{String.t() => [Node.level()]}) :: [Node.t()]
  def add(nodes, levels) when levels == %{}, do: nodes
  def add(nodes, levels), do: Enum.map(nodes, &add_node(&1, levels))

  defp add_node(%Node{} = node, levels) do
    node = %{node | children: Enum.map(node.children, &add_node(&1, levels))}

    case {node.levels, Map.get(levels, node.element)} do
      {[], [_ | _] = own} -> %{node | levels: own, level: "fields"}
      _ -> node
    end
  end

  @typedoc """
  A card: its title and its lines, each a text and a style (`""`,
  `"proven"`, `"estimate"` or `"finding"`).
  """
  @type card :: %{title: String.t(), lines: [{String.t(), String.t()}]}

  @max_card_lines 4

  @doc "The cards of each structure that `levels/1` gives levels, by element id."
  @spec cards(SdmSdk.Output.Input.t()) :: %{String.t() => [card()]}
  def cards(%{inferences: []}), do: %{}

  def cards(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    for {id, _levels} <- levels(input), into: %{} do
      e = by_id[id]
      partners = partners(e, by_id, input.links, input.inferences)
      fields_card = %{title: "fields", lines: [{"#{length(fields(e))} fields", ""}]}

      similar =
        if Enum.any?(partners, &(&1.value != nil)),
          do: [%{title: "similar ≈", lines: partner_lines(partners)}],
          else: []

      family =
        case families(e, input.inferences) do
          [best | _] -> [family_card(best, by_id)]
          [] -> []
        end

      {id, [fields_card | similar ++ family]}
    end
  end

  defp partner_lines(partners) do
    {shown, rest} = Enum.split(partners, @max_card_lines)

    lines =
      for p <- shown do
        if p.value,
          do: {name(p.element) <> approx(p.value), "estimate"},
          else: {name(p.element) <> " · proven", "proven"}
      end

    lines ++ if(rest == [], do: [], else: [{"+ #{length(rest)} more", ""}])
  end

  defp family_card(family, by_id) do
    members = for id <- family.elements, e = by_id[id], e != nil, do: e
    technologies = members |> Enum.map(&technology/1) |> Enum.uniq() |> length()
    found = findings(family, by_id)

    count =
      case length(found) do
        0 -> []
        1 -> [{"1 finding", "finding"}]
        n -> [{"#{n} findings", "finding"}]
      end

    %{
      title: "family ~ " <> decimal(family.value),
      lines:
        [
          {"#{length(members)} structures · #{plural(technologies, "technology", "technologies")}",
           ""}
        ] ++
          count ++ Enum.map(Enum.take(found, 2), &{&1, "finding"})
    }
  end

  defp plural(1, one, _many), do: "1 " <> one
  defp plural(n, _one, many), do: "#{n} " <> many

  defp technology(%Element{type: "class"}), do: "java"
  defp technology(%Element{type: "dataset"}), do: "sql"
  defp technology(%Element{type: "data_type"}), do: "grpc"
  defp technology(%Element{type: type}), do: type

  # What stands out in a family: a meaning that a structure lacks, and a
  # field whose type differs in kind from the most common kind of its
  # meaning, in the order of the meanings, then of the elements.
  defp findings(family, by_id) do
    members = for id <- family.elements, Map.has_key?(by_id, id), do: id

    Enum.flat_map(List.wrap(family.attributes["meanings"]), fn m ->
      fields = List.wrap(m["fields"])
      have = MapSet.new(fields, & &1["element"])

      gaps =
        for id <- members,
            not MapSet.member?(have, id),
            do: "no #{m["name"]} in #{name(by_id[id])}"

      gaps ++ drift(fields, by_id)
    end)
  end

  defp drift(fields, by_id) do
    typed =
      for f <- fields,
          e = by_id[f["element"]],
          e != nil,
          {_, type} = List.keyfind(fields(e), f["field"], 0, {nil, nil}),
          kind = type_kind(type),
          kind != nil,
          do: {e, f["field"], type, kind}

    case typed
         |> Enum.map(&elem(&1, 3))
         |> Enum.frequencies()
         |> Enum.sort_by(fn {k, n} -> {-n, k} end) do
      [{usual, _}, _ | _] ->
        for {e, field, type, kind} <- typed, kind != usual, do: "#{field}: #{type} in #{name(e)}"

      _ ->
        []
    end
  end

  @kinds [
    {"integer", ~w(int integer long short byte bigint smallint tinyint serial bigserial
                   int32 int64 uint32 uint64 sint32 sint64 fixed32 fixed64)},
    {"decimal", ~w(bigdecimal decimal numeric money)},
    {"float", ~w(double float real)},
    {"text", ~w(string varchar char text clob nvarchar character)},
    {"bool", ~w(boolean bool bit)},
    {"time", ~w(instant localdatetime localdate localtime offsetdatetime zoneddatetime date
                timestamp timestamptz time datetime)},
    {"uuid", ~w(uuid)}
  ]

  # The kind of a type for comparing types across technologies, or nil.
  defp type_kind(nil), do: nil

  defp type_kind(type) do
    base =
      type
      |> String.downcase()
      |> String.split(["(", " ", "<"], parts: 2)
      |> hd()

    Enum.find_value(@kinds, fn {kind, names} -> if base in names, do: kind end)
  end

  defp element_levels(e, by_id, input) do
    partners = partners(e, by_id, input.links, input.inferences)

    similar =
      if Enum.any?(partners, &(&1.value != nil)),
        do: [level("similar ≈", e, "compare all", compare_rows(e, partners))],
        else: []

    family =
      case families(e, input.inferences) do
        [best | _] ->
          [level("family", e, "family ~ " <> decimal(best.value), family_rows(e, best, by_id))]

        [] ->
          []
      end

    similar ++ family
  end

  defp level(name, e, title, rows) do
    %{
      name: name,
      children: [
        %Node{
          id: e.id <> "#" <> name,
          kind: :class,
          element: e.id,
          wide: true,
          name: title,
          attributes: Enum.map(rows, &%Member{name: &1})
        }
      ],
      edges: []
    }
  end

  ## Partners and families

  defp partners(e, by_id, links, inferences) do
    proven =
      for l <- links,
          l.type in @same_data,
          other = other_end(l, e.id),
          o = by_id[other],
          o != nil and o.type in @structures do
        %{element: o, value: nil, pairs: proven_pairs(l, e.id)}
      end
      |> Enum.group_by(& &1.element.id)
      |> Enum.map(fn {_id, [first | _] = all} ->
        %{first | pairs: all |> Enum.flat_map(& &1.pairs) |> Enum.uniq()}
      end)
      |> Enum.sort_by(& &1.element.id)

    estimated =
      for i <- inferences,
          i.kind == "similar",
          e.id in i.elements,
          [other] = i.elements -- [e.id],
          o = by_id[other],
          o != nil do
        %{
          element: o,
          value: i.value,
          id: i.id,
          pairs: estimated_pairs(i, other == hd(i.elements))
        }
      end
      |> Enum.sort_by(&{-&1.value, &1.id})

    proven ++ estimated
  end

  defp other_end(%{from: id, to: other}, id), do: other
  defp other_end(%{from: other, to: id}, id), do: other
  defp other_end(_link, _id), do: nil

  defp proven_pairs(l, id) do
    for p <- List.wrap(l.attributes["fields"]),
        {a, b} = pair(l.type, p),
        is_binary(a) and is_binary(b),
        do: if(l.from == id, do: {a, b, nil}, else: {b, a, nil})
  end

  defp pair("maps", p), do: {p["field"], p["column"]}
  defp pair("copies", p), do: {p["from"], p["to"]}
  defp pair(_type, _p), do: {nil, nil}

  defp estimated_pairs(i, swap) do
    for f <- List.wrap(i.attributes["fields"]) do
      if swap,
        do: {f["second"], f["first"], f["value"]},
        else: {f["first"], f["second"], f["value"]}
    end
  end

  defp families(e, inferences) do
    inferences
    |> Enum.filter(&(&1.kind == "family" and e.id in &1.elements))
    |> Enum.sort_by(&{-&1.value, &1.id})
  end

  ## Tables

  # Compare all: the head, then a row per field of the structure, then the
  # partners' fields that pair with none.
  defp compare_rows(e, all) do
    {partners, rest} = Enum.split(all, @max_columns - 1)

    by_mine =
      for p <- partners,
          do: Map.new(p.pairs, fn {mine, theirs, value} -> {mine, {theirs, value}} end)

    own =
      for {name, type} <- fields(e) do
        [cut(field(name, type)) | Enum.zip_with(partners, by_mine, &paired(&1, &2, name))]
      end

    n = length(partners)

    extra =
      for {{p, mine}, i} <- partners |> Enum.zip(by_mine) |> Enum.with_index(),
          paired = mine |> Map.values() |> MapSet.new(&elem(&1, 0)),
          {name, type} <- fields(p.element),
          not MapSet.member?(paired, name) do
        List.duplicate("", i + 1) ++ [cut(field(name, type))] ++ List.duplicate("", n - i - 1)
      end

    head = [cut(name(e)) | Enum.map(partners, &head/1)]
    table(head, own ++ extra) ++ more(Enum.map(rest, &head/1))
  end

  defp more([]), do: []
  defp more(names), do: ["+ #{length(names)} more: " <> Enum.join(names, ", ")]

  defp paired(partner, mine, name) do
    case Map.fetch(mine, name) do
      {:ok, {theirs, value}} ->
        type = partner.element |> fields() |> List.keyfind(theirs, 0, {theirs, nil}) |> elem(1)
        cut(field(theirs, type)) <> approx(value)

      :error ->
        ""
    end
  end

  defp head(%{element: o, value: nil}), do: cut(name(o)) <> " proven"
  defp head(%{element: o, value: value}), do: cut(name(o)) <> approx(value)

  # The family matrix: the structure first, then the other members in the
  # family's order.
  defp family_rows(e, family, by_id) do
    all = [e.id | family.elements -- [e.id]] |> Enum.filter(&Map.has_key?(by_id, &1))
    {members, rest} = Enum.split(all, @max_columns)

    rows =
      for m <- List.wrap(family.attributes["meanings"]) do
        cells = Enum.group_by(List.wrap(m["fields"]), & &1["element"], & &1["field"])
        for id <- members, do: cells |> Map.get(id, ["–"]) |> Enum.join(", ") |> cut()
      end

    head = Enum.map(members, &cut(name(by_id[&1])))

    table(head, rows) ++
      more(Enum.map(rest, &name(by_id[&1])))
  end

  defp table(head, rows) do
    rows = Enum.take(rows, @max_rows)
    cells = [head | rows]

    widths =
      cells
      |> Enum.zip_with(& &1)
      |> Enum.map(fn column -> column |> Enum.map(&String.length/1) |> Enum.max() end)

    [first | rest] = Enum.map(cells, &line(&1, widths))
    rule = Enum.map_join(widths, "─┼─", &String.duplicate("─", &1))
    [first, rule | rest]
  end

  defp line(cells, widths) do
    cells
    |> Enum.zip_with(widths, &String.pad_trailing/2)
    |> Enum.join(" │ ")
    |> String.trim_trailing()
  end

  defp cut(text) do
    if String.length(text) > @max_cell,
      do: String.slice(text, 0, @max_cell - 1) <> "…",
      else: text
  end

  defp name(%Element{} = e), do: e.name || e.key

  defp field(name, nil), do: name
  defp field(name, type), do: name <> ": " <> type

  defp approx(nil), do: ""
  defp approx(value), do: " ~ " <> decimal(value)

  defp decimal(100), do: "1.00"
  defp decimal(value), do: "0." <> String.pad_leading(Integer.to_string(value), 2, "0")

  @doc false
  # The fields of a structure in its order, with short types.
  @spec fields(Element.t()) :: [{String.t(), String.t() | nil}]
  def fields(%Element{type: "class"} = e) do
    for f <- List.wrap(e.attributes["fields"]),
        is_binary(f["name"]),
        not Enum.any?(f["access"] || [], &(&1 in ["static", "synthetic"])),
        do: {f["name"], short(f["type"])}
  end

  def fields(%Element{type: "dataset"} = e) do
    for c <- List.wrap(get_in(e.attributes, ["sql", "columns"])),
        is_binary(c["name"]),
        do: {c["name"], c["type"]}
  end

  def fields(%Element{type: "data_type"} = e) do
    for f <- List.wrap(get_in(e.attributes, ["grpc", "fields"])), is_binary(f["name"]) do
      {f["name"], short(f["type"])}
    end
  end

  def fields(_element), do: []

  defp short(type) when is_binary(type),
    do: type |> String.split(".") |> List.last() |> String.replace("$", ".")

  defp short(_type), do: nil
end
