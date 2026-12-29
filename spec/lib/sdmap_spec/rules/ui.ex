# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.Rules.Ui do
  @moduledoc """
  The rules for user interfaces that the map schema cannot express: the
  ends of `offers`, `includes` and `leads_to` links, circles of
  `includes`, the outcomes of interactions, which element types may have
  the attributes `ui`, `embedded_code` and `diagnostics`, their order, and
  the `source_order` of siblings, and the ends of the links that carry
  information: `carries` (from an interaction or an operation) and
  `presents`. `SdmapSpec.Rules` lists them all.
  """

  @structure ~w(screen area ui_element)
  @offerers ~w(screen area ui_element function)
  @states ~w(screen area)
  @links ~w(offers includes leads_to presents carries)
  @data_holders ~w(unit data_type)
  @roles ~w(both request response message)

  @doc """
  The errors of these rules in the elements and links of a map that
  matches its schema, as `{pointer, message}` pairs.
  """
  @spec errors([map()], [map()]) :: [SdmapSpec.error()]
  def errors(elements, links) do
    by_id = Map.new(elements, &{&1["id"], &1})

    indexed_links =
      for {%{"type" => type}, _} = link <- Enum.with_index(links), type in @links, do: link

    link_errors(indexed_links, by_id) ++
      includes_cycle_errors(indexed_links, by_id) ++
      element_errors(elements) ++
      source_order_errors(elements)
  end

  defp link_errors(indexed_links, by_id) do
    for {link, index} <- indexed_links,
        from = by_id[link["from"]],
        to = by_id[link["to"]],
        from != nil and to != nil,
        error <- link_error(link, from, to, "/links/#{index}"),
        do: error
  end

  defp link_error(%{"type" => "offers"}, from, _to, path) do
    if from["type"] in @offerers,
      do: [],
      else: [{path, "must lead from a screen, an area, a ui_element or a function"}]
  end

  defp link_error(%{"type" => "includes"}, from, to, path) do
    if from["type"] in @states and to["type"] == "area",
      do: [],
      else: [{path, "must lead from a screen or an area to an area"}]
  end

  defp link_error(%{"type" => "leads_to"} = link, from, to, path) do
    if from["type"] == "interaction" and to["type"] in @states,
      do:
        outcome_ref_errors(link["attributes"]["outcomes"], from, path <> "/attributes/outcomes"),
      else: [{path, "must lead from an interaction to a screen or an area"}]
  end

  defp link_error(%{"type" => "presents", "attributes" => attributes}, from, to, path) do
    ends =
      if from["type"] in @structure and to["type"] in @data_holders,
        do: [],
        else: [
          {path, "must lead from a screen, an area or a ui_element to a unit or a data_type"}
        ]

    fields =
      if Map.has_key?(attributes, "object_errors"),
        do: [],
        else: some_fields(attributes, ["edits", "errors", "shows"], path)

    ends ++ fields
  end

  defp link_error(%{"type" => "carries", "attributes" => attributes}, from, to, path),
    do: carries_error(from["type"], to["type"], attributes, path)

  defp carries_error("operation", to_type, attributes, path) when to_type in @data_holders,
    do: role_error(attributes, ["request", "response", "both"], "an operation", path)

  defp carries_error("channel", to_type, attributes, path) when to_type in @data_holders,
    do: role_error(attributes, ["message"], "a channel", path)

  defp carries_error("dataset", "data_type", attributes, path) do
    if attributes == %{}, do: [], else: [{path <> "/attributes", "must be empty from a dataset"}]
  end

  defp carries_error("interaction", to_type, attributes, path) when to_type in @data_holders do
    cond do
      Map.has_key?(attributes, "role") ->
        [{path <> "/attributes", "must have input or output, not a role, from an interaction"}]

      Map.has_key?(attributes, "input") or Map.has_key?(attributes, "output") ->
        []

      true ->
        [{path <> "/attributes", "must have input or output"}]
    end
  end

  defp carries_error(_from_type, _to_type, _attributes, path) do
    [
      {path,
       "must lead from an operation, a channel or an interaction to a unit or a data_type, or from a dataset to a data_type"}
    ]
  end

  # A role that is no role at all the schema reports.
  defp role_error(attributes, roles, from, path) do
    role = attributes["role"]

    cond do
      not (role in roles or (is_binary(role) and role not in @roles)) ->
        [{path <> "/attributes", "must have a role (#{Enum.join(roles, " or ")}) from #{from}"}]

      is_binary(attributes["many"]) and role != "both" ->
        [{path <> "/attributes", "may name the side that is many only with the role both"}]

      true ->
        []
    end
  end

  # At least one of the lists names a field, or the errors of the
  # object as a whole are shown.
  defp some_fields(attributes, keys, path) do
    if Enum.any?(keys, &match?([_ | _], attributes[&1])),
      do: [],
      else: [
        {path <> "/attributes",
         "must name a field in #{Enum.join(keys, " or ")} or have object_errors"}
      ]
  end

  defp outcome_ref_errors(names, interaction, path) do
    known = interaction["attributes"] |> Map.get("outcomes", []) |> MapSet.new(& &1["name"])

    sorted = if names == Enum.sort(names), do: [], else: [{path, "must be sorted"}]

    unknown =
      for {name, i} <- Enum.with_index(names),
          not MapSet.member?(known, name),
          do: {"#{path}/#{i}", "must name an outcome of the interaction"}

    sorted ++ unknown
  end

  # An `includes` link is in a circle if its `to` leads back to its `from`.
  defp includes_cycle_errors(indexed_links, by_id) do
    includes =
      for {%{"type" => "includes"} = link, index} <- indexed_links,
          Map.has_key?(by_id, link["from"]) and Map.has_key?(by_id, link["to"]),
          do: {link, index}

    graph =
      includes
      |> Enum.group_by(fn {l, _} -> l["from"] end, fn {l, _} -> l["to"] end)

    for {link, index} <- includes,
        reaches?([link["to"]], link["from"], graph, %{}),
        do: {"/links/#{index}", "must not lead in a circle of includes links"}
  end

  defp reaches?([], _target, _graph, _seen), do: false
  defp reaches?([target | _], target, _graph, _seen), do: true

  defp reaches?([id | rest], target, graph, seen) do
    if Map.has_key?(seen, id),
      do: reaches?(rest, target, graph, seen),
      else: reaches?(Map.get(graph, id, []) ++ rest, target, graph, Map.put(seen, id, true))
  end

  defp element_errors(elements) do
    for {element, index} <- Enum.with_index(elements),
        error <- element_error(element, "/elements/#{index}/attributes"),
        do: error
  end

  defp element_error(%{"type" => type, "attributes" => attributes}, path) do
    placement =
      for {key, types, message} <- [
            {"ui", @structure, "is only for screens, areas and UI elements"},
            {"embedded_code", @structure, "is only for screens, areas and UI elements"},
            {"diagnostics", @states, "is only for screens and areas"}
          ],
          Map.has_key?(attributes, key),
          type not in types,
          do: {"#{path}/#{key}", message}

    placement ++
      sorted(attributes["embedded_code"], "#{path}/embedded_code", &code_key/1) ++
      sorted(attributes["diagnostics"], "#{path}/diagnostics", &diagnostic_key/1) ++
      outcome_errors(type, attributes["outcomes"], "#{path}/outcomes")
  end

  defp outcome_errors("interaction", outcomes, path) when is_list(outcomes) do
    feedback =
      for {outcome, i} <- Enum.with_index(outcomes),
          error <- sorted(outcome["feedback"], "#{path}/#{i}/feedback", &feedback_key/1),
          do: error

    sorted(outcomes, path, & &1["name"]) ++ feedback
  end

  defp outcome_errors(_type, _outcomes, _path), do: []

  defp code_key(code), do: {code["path"], code["offset"], code["kind"]}

  defp diagnostic_key(d) do
    {d["path"] || "", d["line"] || 0, d["column"] || 0, d["code"], d["analyzer"],
     d["detail"] || ""}
  end

  defp feedback_key(f), do: {f["kind"], f["side"] || "", f["key"] || "", f["text"] || ""}

  defp sorted(nil, _path, _key), do: []

  defp sorted(items, path, key) do
    keys = Enum.map(items, key)

    cond do
      keys != Enum.sort(keys) -> [{path, "must be sorted"}]
      keys != Enum.uniq(keys) -> [{path, "must not have two items with the same sort key"}]
      true -> []
    end
  end

  # The source orders of the children of one element are 0, 1, 2, …
  defp source_order_errors(elements) do
    elements
    |> Enum.with_index()
    |> Enum.filter(fn {e, _} -> is_integer(get_in(e, ["attributes", "ui", "source_order"])) end)
    |> Enum.group_by(fn {e, _} -> e["parent"] end)
    |> Enum.flat_map(fn {_parent, children} ->
      orders = Enum.map(children, fn {e, _} -> e["attributes"]["ui"]["source_order"] end)
      count = length(children)
      repeated = orders -- Enum.uniq(orders)

      for {e, index} <- children,
          order = e["attributes"]["ui"]["source_order"],
          order >= count or order in repeated,
          do:
            {"/elements/#{index}/attributes/ui/source_order",
             "must rank it among the children of its parent, from 0 without gaps or repeats"}
    end)
  end
end
