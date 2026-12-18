# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmMermaid.Ui do
  @moduledoc """
  The user interfaces of a map in the `README.md` of the output `mermaid`,
  one section per group of `SdmUml.Ui`:

    * the flow of the group as a Mermaid `stateDiagram-v2` (screens and
      areas are states, the interactions offered on them transitions; a
      shared area is one state, and the screens that include it say
      `+ <area>`), also written as a `.mmd` file;
    * each screen and shared area of the group: its structure in source
      order, with the interaction each element offers (or the operation it
      requests), and its diagnostics, marked ⚠;
    * a table of the group's interactions: where they are offered, what
      they request, which code serves that, and their outcomes with the
      screens they lead to.

  Interactions whose next state is not known have no transition; the text
  says how many there are. Every name is escaped (`SdmMermaid.Markdown`,
  `SdmUml.Mermaid.escape/1`).
  """

  alias SdmMermaid.Markdown

  @typedoc "A diagram of the README with the Markdown that follows it."
  @type diagram :: %{
          node: String.t(),
          path: [String.t()],
          type: :state_diagram,
          text: String.t(),
          details: iodata()
        }

  @doc "The sections of the map's user interfaces, in the order of `SdmUml.Ui.groups/2`."
  @spec diagrams([SdmSdk.Element.t()], [SdmSdk.Link.t()]) :: [diagram()]
  def diagrams(elements, links) do
    for group <- SdmUml.Ui.groups(elements, links) do
      %{
        node: "ui/" <> group.artifact <> "/" <> group.name,
        path: ["UI", group.artifact_name, group.name],
        type: :state_diagram,
        text: SdmUml.Ui.mermaid(group),
        details: details(group)
      }
    end
  end

  defp details(group) do
    without = Enum.count(group.interactions, &(not leads_somewhere?(&1)))

    [
      "\nScreens and areas are states, the interactions offered on them transitions",
      if(without > 0,
        do: [
          "; ",
          Integer.to_string(without),
          " interaction",
          if(without == 1, do: " has", else: "s have"),
          " no known next state and no transition"
        ],
        else: []
      ),
      ".\n",
      Enum.map(group.members, &member/1),
      interactions(group.interactions)
    ]
  end

  defp leads_somewhere?(interaction),
    do: Enum.any?(interaction.outcomes, &(&1.leads_to != []))

  defp member(member) do
    title = if member.type == "screen", do: "Screen", else: "Shared area"
    count = length(member.diagnostics)

    facts =
      [Markdown.escape(member.key)] ++
        if(member.kind, do: [Markdown.escape(member.kind)], else: []) ++
        if(member.includes == [],
          do: [],
          else: ["includes " <> Enum.map_join(member.includes, ", ", &Markdown.escape/1)]
        ) ++
        if(count > 0, do: ["⚠ #{count} diagnostic#{if count == 1, do: "", else: "s"}"], else: [])

    [
      "\n### ",
      title,
      " ",
      Markdown.escape(member.name),
      if(count > 0, do: " ⚠", else: ""),
      "\n\n",
      Enum.intersperse(facts, " · "),
      "\n",
      structure(member.structure),
      diagnostics(member.diagnostics)
    ]
  end

  defp structure([]), do: "\nNo structure was recognized.\n"
  defp structure(nodes), do: ["\nStructure:\n\n", Enum.map(nodes, &node(&1, 0))]

  defp node(node, depth) do
    [
      String.duplicate("  ", depth),
      "- ",
      Markdown.escape(node.name),
      label(node),
      if(node.conditional, do: " (conditional)", else: ""),
      if(node.repeated, do: " (repeated)", else: ""),
      targets(" → ", node.offers),
      targets(" → requests ", node.requests),
      "\n",
      Enum.map(node.children, &node(&1, depth + 1))
    ]
  end

  # The label, when the local name does not already end with it.
  defp label(%{label: nil}), do: ""

  defp label(%{label: label, name: name}) do
    if String.ends_with?(String.downcase(name), " " <> String.downcase(label)),
      do: "",
      else: [" “", Markdown.escape(label), "”"]
  end

  defp targets(_prefix, []), do: ""

  defp targets(prefix, addresses),
    do: [prefix, Enum.map_join(addresses, ", ", &Markdown.escape/1)]

  defp diagnostics([]), do: ""

  defp diagnostics(diagnostics) do
    [
      "\nDiagnostics:\n\n",
      for d <- diagnostics do
        [
          "- ⚠ ",
          Markdown.escape(d["code"]),
          if(d["detail"], do: [": ", Markdown.escape(d["detail"])], else: ""),
          location(d),
          " (",
          Markdown.escape(d["analyzer"]),
          ")\n"
        ]
      end
    ]
  end

  defp location(%{"path" => path} = d) do
    position =
      [d["line"], d["column"]] |> Enum.reject(&is_nil/1) |> Enum.map(&[":", to_string(&1)])

    [" at ", Markdown.escape(path), position]
  end

  defp location(_), do: ""

  defp interactions([]), do: "\nNo interactions are offered here.\n"

  defp interactions(interactions) do
    [
      "\n### Interactions\n\n",
      "| Interaction | Offered at | Requests | Served by | Outcomes |\n",
      "|---|---|---|---|---|\n",
      Enum.map(interactions, &row/1)
    ]
  end

  defp row(interaction) do
    cells = [
      Markdown.escape(interaction.address),
      list(interaction.offered_at, &Markdown.escape/1),
      list(interaction.requests, &request/1),
      list(interaction.requests, &served_by/1),
      outcomes(interaction.outcomes)
    ]

    ["| ", Enum.intersperse(cells, " | "), " |\n"]
  end

  defp list([], _fun), do: "—"
  defp list(items, fun), do: items |> Enum.map(fun) |> Enum.intersperse("; ")

  defp request(r) do
    [r.technology, r.namespace, r.address]
    |> Enum.reject(&is_nil/1)
    |> Enum.map_join(" ", &Markdown.escape/1)
  end

  defp served_by(%{served_by: []}), do: "not served by code of the map"

  defp served_by(%{served_by: served}) do
    Enum.map_join(served, ", ", fn s ->
      Markdown.escape(s.name) <> if(s.heuristic, do: " (heuristic)", else: "")
    end)
  end

  defp outcomes([]), do: "next state not known"

  defp outcomes(outcomes) do
    outcomes
    |> Enum.map(fn o ->
      [
        Markdown.escape(o.name),
        if(o.heuristic, do: " (heuristic)", else: ""),
        case o.leads_to do
          [] ->
            ": next state not known"

          targets ->
            [
              " → ",
              Enum.map_join(targets, ", ", fn t ->
                Markdown.escape(t.name) <> if(t.heuristic, do: " (heuristic)", else: "")
              end)
            ]
        end
      ]
    end)
    |> Enum.intersperse("; ")
  end
end
