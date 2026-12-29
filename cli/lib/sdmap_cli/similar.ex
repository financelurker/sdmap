# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Similar do
  @moduledoc """
  The data structures that hold the same data as one structure (a class, a
  table or a protobuf message), for `sdmap query similar`, `sdmap query family`
  and `sdmap diagram structure --similar`.

  Partners are proven by facts (`maps`, `copies` and `represents` links
  between two structures) or estimated by an inferencer (inferences of
  kind `similar`). Families are inferences of kind `family`. A structure
  that a contract carries holds the same data as the one that the contract
  it meets in another map carries in the same role (`across/4`), such as
  the body of a call and the body its provider takes.

  `table/3` draws a structure and its partners as one Markdown table,
  "compare all": a column per structure, the structure itself first, then
  the proven partners, then the estimated ones by value; a row per
  meaning, the structure's fields in their order first, then the fields of
  partners that pair with none of them. An estimated column and its field
  pairs carry their value as `~ 0.83`, which says how well the fields
  match, not a probability.
  """

  alias SdmapSdk.{ClassName, Element, Inference, Link}

  @same_data ~w(maps copies represents)
  @structures ~w(unit dataset data_type)

  @typedoc """
  A partner: the other structure, the link type that proves it or the
  inference that estimates it, and the field pairs, the structure's own
  field first, with the pair's value if estimated.
  """
  @type partner :: %{
          required(:element) => Element.t(),
          required(:proven) => String.t() | nil,
          required(:inference) => Inference.t() | nil,
          required(:pairs) => [{String.t(), String.t(), 0..100 | nil}],
          optional(:map) => String.t(),
          optional(:via) => [via()]
        }

  @typedoc """
  A contract through which a partner in another map is proven: the
  contract there, its technology and name, and whether the two contracts
  meet for certain.
  """
  @type via :: %{id: String.t(), technology: String.t(), name: String.t(), certain: boolean()}

  @doc "Whether an element is of a type that can hold data as a structure."
  @spec structure?(Element.t()) :: boolean()
  def structure?(element), do: element.type in @structures

  @doc """
  The partners of `element`: the proven ones (sorted by link type, then by
  the other element's id), then the estimated ones (the highest value
  first, then by inference id).
  """
  @spec partners(Element.t(), %{String.t() => Element.t()}, [Link.t()], [Inference.t()]) ::
          [partner()]
  def partners(element, by_id, links, inferences) do
    proven =
      for link <- links,
          link.type in @same_data,
          other = partner(link.from, link.to, element.id),
          other != nil,
          other_element = by_id[other],
          other_element != nil and structure?(other_element) do
        %{
          element: other_element,
          proven: link.type,
          inference: nil,
          pairs: proven_pairs(link, element.id)
        }
      end
      |> Enum.group_by(&{&1.proven, &1.element.id})
      |> Enum.map(fn {_key, [first | _] = all} ->
        %{first | pairs: all |> Enum.flat_map(& &1.pairs) |> Enum.uniq() |> Enum.sort()}
      end)
      |> Enum.sort_by(&{&1.proven, &1.element.id})

    estimated =
      for i <- inferences,
          i.kind == "similar",
          element.id in i.elements,
          [other] = i.elements -- [element.id],
          Map.has_key?(by_id, other) do
        %{
          element: by_id[other],
          proven: nil,
          inference: i,
          pairs: estimated_pairs(i, other == hd(i.elements))
        }
      end
      |> Enum.sort_by(&{-&1.inference.value, &1.inference.id})

    proven ++ estimated
  end

  @doc """
  The partners of `element` in other maps, proven by contracts: for each
  contract of its map that carries it (its `carries` `links`), the
  contracts it meets in other maps (`meets`, by contract id, as
  `SdmapCore.Across` pairs them in both directions), and there the
  structures that those carry in one of the same roles. `open` gives,
  for another map by name, its element by id and the `carries` links of
  a contract by id, or `:error` if it is not built. Each partner names its map and the contracts (`via`); its fields
  pair with the element's by name. Sorted by map, then by id.
  """
  @spec across(
          Element.t(),
          [Link.t()],
          (String.t() -> [map()]),
          (String.t() ->
             {:ok, (String.t() -> Element.t() | nil), (String.t() -> [Link.t()])} | :error)
        ) :: [partner()]
  def across(element, links, meets, open) do
    met =
      for %Link{type: "carries", to: to, from: contract} = l <- links,
          to == element.id,
          roles = roles(l.attributes),
          roles != [],
          m <- meets.(contract),
          do: {roles, m}

    opened = met |> Enum.map(&elem(&1, 1).map) |> Enum.uniq() |> Map.new(&{&1, open.(&1)})

    for {roles, m} <- met,
        {:ok, element_of, carries_of} <- [opened[m.map]],
        %Link{type: "carries", to: other, attributes: a} <- carries_of.(m.id),
        Enum.any?(roles(a), &(&1 in roles)),
        %Element{} = other_element <- [element_of.(other)],
        structure?(other_element) do
      via = %{id: m.id, technology: m.technology, name: m.name, certain: m.certain}
      {{m.map, other}, other_element, via}
    end
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {{map, _id}, [{_, other, _} | _] = all} ->
      %{
        element: other,
        proven: "across",
        inference: nil,
        pairs: same_names(element, other),
        map: map,
        via: all |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Enum.sort_by(&{&1.name, &1.id})
      }
    end)
  end

  defp roles(attributes), do: for({role, _many} <- SdmapSpec.Carries.roles(attributes), do: role)

  # Fields of the same name, as data that a contract carries is written
  # and read by its field names.
  defp same_names(element, other) do
    theirs = other |> fields() |> MapSet.new(&elem(&1, 0))
    for {name, _type} <- fields(element), MapSet.member?(theirs, name), do: {name, name, nil}
  end

  defp partner(id, other, id), do: other
  defp partner(other, id, id), do: other
  defp partner(_from, _to, _id), do: nil

  # The field pairs of a maps (field, column) or copies (from, to) link,
  # the element's own field first.
  defp proven_pairs(link, id) do
    pairs =
      for p <- List.wrap(link.attributes["fields"]),
          {a, b} = pair(link.type, p),
          is_binary(a) and is_binary(b),
          do: if(link.from == id, do: {a, b, nil}, else: {b, a, nil})

    Enum.uniq(pairs)
  end

  defp pair("maps", p), do: {p["field"], p["column"]}
  defp pair("copies", p), do: {p["from"], p["to"]}
  defp pair(_type, _p), do: {nil, nil}

  defp estimated_pairs(inference, swap) do
    for f <- List.wrap(inference.attributes["fields"]) do
      if swap,
        do: {f["second"], f["first"], f["value"]},
        else: {f["first"], f["second"], f["value"]}
    end
  end

  @doc "The families (inferences of kind `family`) that hold `element`, by value, then id."
  @spec families(Element.t(), [Inference.t()]) :: [Inference.t()]
  def families(element, inferences) do
    inferences
    |> Enum.filter(&(&1.kind == "family" and element.id in &1.elements))
    |> Enum.sort_by(&{-&1.value, &1.id})
  end

  @doc """
  The fields of a structure in the order it declares them, each with its
  type as the code writes it, shortened to the simple name: the instance
  fields of a class, the columns of a table, the properties of a graph's
  nodes or relationships, the fields of a message.
  """
  @spec fields(Element.t()) :: [{String.t(), String.t() | nil}]
  def fields(%Element{type: "unit"} = e) do
    for f <- List.wrap(e.attributes["fields"]),
        is_binary(f["name"]),
        not Enum.any?(f["access"] || [], &(&1 in ["static", "synthetic"])),
        do: {f["name"], short(f["type"])}
  end

  def fields(%Element{type: "dataset"} = e) do
    columns =
      for c <- List.wrap(own(e, "columns")),
          is_binary(c["name"]),
          do: {c["name"], c["type"]}

    properties =
      for p <- List.wrap(get_in(e.attributes, ["graph", "properties"])),
          is_binary(p["name"]),
          do: {p["name"], SdmapUml.Build.simple_type(p["type"])}

    columns ++ properties
  end

  def fields(%Element{type: "data_type"} = e) do
    for f <- List.wrap(own(e, "fields")), is_binary(f["name"]) do
      type = short(f["type"])
      {f["name"], if(f["label"] == "repeated" and type, do: "repeated " <> type, else: type)}
    end
  end

  def fields(_element), do: []

  # A member that a technology defines, by the attribute named after it.
  defp own(element, member) do
    Enum.find_value(Enum.sort(element.attributes), fn
      {_technology, %{^member => list}} -> list
      _ -> nil
    end)
  end

  defp short(type) when is_binary(type),
    do: ClassName.short(type)

  defp short(_type), do: nil

  @doc "A value of 0..100 as it is shown: `~ 0.83`."
  @spec approx(0..100) :: String.t()
  def approx(100), do: "~ 1.00"
  def approx(value), do: "~ 0." <> String.pad_leading(Integer.to_string(value), 2, "0")

  @doc """
  The Markdown table of `element` and its partners (see the module doc),
  with `text` making map text safe for one line (such as
  `SdmapCli.Query.text/1`). Cells escape `|`.
  """
  @spec table(Element.t(), [partner()], (String.t() -> String.t())) :: String.t()
  def table(element, partners, text) do
    # For each partner, its field and value by the element's field.
    by_mine =
      for p <- partners do
        Map.new(p.pairs, fn {mine, theirs, value} -> {mine, {theirs, value}} end)
      end

    rows =
      for {name, _type} <- fields(element) do
        [
          cell(element, name, nil, text)
          | for({p, mine} <- Enum.zip(partners, by_mine), do: paired_cell(p, mine, name, text))
        ]
      end

    # The fields of each partner that pair with none of the element's.
    n = length(partners)

    extra =
      for {{p, mine}, i} <- partners |> Enum.zip(by_mine) |> Enum.with_index(),
          paired = mine |> Map.values() |> MapSet.new(&elem(&1, 0)),
          {name, _type} <- fields(p.element),
          not MapSet.member?(paired, name) do
        List.duplicate("", i + 1) ++
          [cell(p.element, name, nil, text)] ++ List.duplicate("", n - i - 1)
      end

    head = [header(element, nil, text) | Enum.map(partners, &header(&1.element, &1, text))]
    lines = [head, List.duplicate("---", n + 1)] ++ rows ++ extra
    Enum.map_join(lines, "", fn cells -> "| " <> Enum.join(cells, " | ") <> " |\n" end)
  end

  defp paired_cell(partner, mine, name, text) do
    case Map.fetch(mine, name) do
      {:ok, {theirs, value}} -> cell(partner.element, theirs, value, text)
      :error -> ""
    end
  end

  defp header(element, nil, text),
    do: escape(text.(element.name || element.key) <> " (" <> element.type <> ")")

  defp header(element, %{proven: "across", map: map, via: via}, text),
    do:
      escape(
        text.(element.name || element.key) <>
          " (" <>
          element.type <>
          ", " <>
          across_kind(via) <> " in map " <> text.(map) <> " via " <> via_text(via, text) <> ")"
      )

  defp header(element, %{proven: type}, text) when is_binary(type),
    do:
      escape(
        text.(element.name || element.key) <> " (" <> element.type <> ", proven: " <> type <> ")"
      )

  defp header(element, %{inference: i}, text),
    do:
      escape(
        text.(element.name || element.key) <> " (" <> element.type <> ") " <> approx(i.value)
      )

  @doc """
  Whether a partner in another map is `proven`, through a contract that
  meets for certain, or only `possible`.
  """
  @spec across_kind([via()]) :: String.t()
  def across_kind(via), do: if(Enum.any?(via, & &1.certain), do: "proven", else: "possible")

  @doc """
  The contracts of a partner in another map as they are shown: `«kafka»
  orders.paid`; if any is met for certain, `(possible)` after those that
  are not.
  """
  @spec via_text([via()], (String.t() -> String.t())) :: String.t()
  def via_text(via, text) do
    mark = across_kind(via) == "proven"

    Enum.map_join(via, ", ", fn v ->
      "«#{text.(v.technology)}» #{text.(v.name)}" <>
        if(mark and not v.certain, do: " (possible)", else: "")
    end)
  end

  defp cell(element, name, value, text) do
    type = element |> fields() |> List.keyfind(name, 0, {name, nil}) |> elem(1)
    shown = if type, do: name <> ": " <> type, else: name
    escape(text.(shown)) <> if(value, do: " " <> approx(value), else: "")
  end

  defp escape(text), do: String.replace(text, "|", "\\|")
end
