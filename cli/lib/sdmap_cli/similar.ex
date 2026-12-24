# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Similar do
  @moduledoc """
  The data structures that hold the same data as one structure (a class, a
  table or a protobuf message), for `sdmap query similar`, `sdmap query family`
  and `sdmap diagram structure --similar`.

  Partners are proven by facts (`maps`, `copies` and `represents` links
  between two structures) or estimated by an inferencer (inferences of
  kind `similar`). Families are inferences of kind `family`.

  `table/3` draws a structure and its partners as one Markdown table,
  "compare all": a column per structure, the structure itself first, then
  the proven partners, then the estimated ones by value; a row per
  meaning, the structure's fields in their order first, then the fields of
  partners that pair with none of them. An estimated column and its field
  pairs carry their value as `~ 0.83`, which says how well the fields
  match, not a probability.
  """

  alias SdmapSdk.{Element, Inference, Link}

  @same_data ~w(maps copies represents)
  @structures ~w(unit dataset data_type)

  @typedoc """
  A partner: the other structure, the link type that proves it or the
  inference that estimates it, and the field pairs, the structure's own
  field first, with the pair's value if estimated.
  """
  @type partner :: %{
          element: Element.t(),
          proven: String.t() | nil,
          inference: Inference.t() | nil,
          pairs: [{String.t(), String.t(), 0..100 | nil}]
        }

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
    do: type |> String.split(".") |> List.last() |> String.replace("$", ".")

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

  defp cell(element, name, value, text) do
    type = element |> fields() |> List.keyfind(name, 0, {name, nil}) |> elem(1)
    shown = if type, do: name <> ": " <> type, else: name
    escape(text.(shown)) <> if(value, do: " " <> approx(value), else: "")
  end

  defp escape(text), do: String.replace(text, "|", "\\|")
end
