# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMermaid.Ui do
  @moduledoc """
  The user interfaces of a map in the `README.md` of the output `mermaid`,
  one section per group of `SdmapUml.Ui`:

    * the flow of the group as a Mermaid `stateDiagram-v2` (screens and
      areas are states, the interactions offered on them transitions; a
      shared area is one state, and the screens that include it say
      `+ <area>`), also written as a `.mmd` file;
    * each screen and shared area of the group: its structure in source
      order, with the interaction each element offers (or the operation it
      requests) and the fields it shows, edits or shows the validation
      errors of (`presents`), and its diagnostics, marked ⚠;
    * a table of the group's interactions: where they are offered, what
      they request, which code serves that, the information they carry
      (`carries`), and their outcomes with their feedback and the screens
      they lead to.

  Interactions whose next state is not known have no transition; the text
  says how many there are. Every name is escaped (`SdmapMermaid.Markdown`,
  `SdmapUml.Mermaid.escape/1`).
  """

  alias SdmapMermaid.Markdown

  @typedoc "A diagram of the README with the Markdown that follows it."
  @type diagram :: %{
          node: String.t(),
          path: [String.t()],
          type: :state_diagram,
          text: String.t(),
          details: iodata()
        }

  @doc "The sections of the map's user interfaces, in the order of `SdmapUml.Ui.groups/2`."
  @spec diagrams([SdmapSdk.Element.t()], [SdmapSdk.Link.t()]) :: [diagram()]
  def diagrams(elements, links) do
    for group <- SdmapUml.Ui.groups(elements, links) do
      %{
        node: "ui/" <> group.artifact <> "/" <> group.name,
        path: ["UI", group.artifact_name, group.name],
        type: :state_diagram,
        text: SdmapUml.Ui.mermaid(group),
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
      information(member.presents),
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
      offers(node),
      targets(" → requests ", node.requests),
      presented(node.presents),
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

  defp offers(%{offers: []}), do: ""

  defp offers(node) do
    [
      " → ",
      Enum.map_intersperse(node.offers, ", ", fn address ->
        [Markdown.escape(address), hints(Map.get(node.hints, address, %{}))]
      end)
    ]
  end

  # How the element starts the interaction: `(on click, target #visits,
  # swap outerHTML)`.
  defp hints(hints) when hints == %{}, do: ""

  defp hints(hints) do
    parts =
      for {key, prefix} <- [{"event", "on "}, {"target", "target "}, {"swap", "swap "}],
          value = hints[key],
          value != nil,
          do: prefix <> Markdown.escape(value)

    [" (", Enum.join(parts, ", "), ")"]
  end

  defp targets(_prefix, []), do: ""

  defp targets(prefix, addresses),
    do: [prefix, Enum.map_join(addresses, ", ", &Markdown.escape/1)]

  defp information([]), do: ""

  defp information(presents),
    do: ["\nInformation:\n\n", Enum.map(presents, &["- ", fields_of(&1), "\n"])]

  defp presented(presents), do: Enum.map(presents, &[" · ", fields_of(&1)])

  # What an element shows, edits and shows the errors of, of one class.
  defp fields_of(p) do
    fields =
      for {verb, paths} <- [shows: p.shows, edits: p.edits, errors: p.errors], paths != [] do
        [Atom.to_string(verb), " ", Enum.map_join(paths, ", ", &Markdown.escape/1)]
      end

    # The errors of the object as a whole: all of them, or only those
    # that belong to no field.
    fields = if p.object_errors, do: fields ++ [["errors (", p.object_errors, ")"]], else: fields

    [
      Markdown.escape(p.class),
      ": ",
      Enum.intersperse(fields, "; "),
      if(p.heuristic, do: " (heuristic)", else: "")
    ]
  end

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
      "| Interaction | Offered at | Requests | Served by | Carries | Outcomes |\n",
      "|---|---|---|---|---|---|\n",
      Enum.map(interactions, &row/1)
    ]
  end

  defp row(interaction) do
    cells = [
      Markdown.escape(interaction.address),
      list(interaction.offered_at, &Markdown.escape/1),
      list(interaction.requests, &request/1),
      served(interaction),
      list(interaction.carries, &carried/1),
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

  # A script in the browser handles an interaction that requests nothing.
  defp served(%{requests: [], address: "script " <> _}),
    do: "a script in the browser (its body is not analyzed)"

  defp served(interaction), do: list(interaction.requests, &served_by/1)

  defp served_by(%{served_by: []}), do: "not served by code of the map"

  defp served_by(%{served_by: served}) do
    Enum.map_join(served, ", ", fn s ->
      Markdown.escape(s.name) <> if(s.heuristic, do: " (heuristic)", else: "")
    end)
  end

  defp carried(c) do
    [
      Markdown.escape(c.class),
      if(c.name, do: [" as ", Markdown.escape(c.name)], else: ""),
      fields(" in: ", c.input),
      fields(" out: ", c.output),
      if(c.heuristic, do: " (heuristic)", else: "")
    ]
  end

  defp fields(_prefix, nil), do: ""
  defp fields(prefix, []), do: [prefix, "the whole object"]
  defp fields(prefix, paths), do: [prefix, Enum.map_join(paths, ", ", &Markdown.escape/1)]

  defp feedback([]), do: ""

  defp feedback(list) do
    [
      " (feedback: ",
      Enum.map_join(list, ", ", fn f ->
        [
          f["kind"],
          f["side"] && "from the " <> f["side"],
          f["key"],
          f["text"] && "“" <> f["text"] <> "”"
        ]
        |> Enum.reject(&is_nil/1)
        |> Enum.map_join(" ", &Markdown.escape/1)
      end),
      ")"
    ]
  end

  defp outcomes([]), do: "next state not known"

  defp outcomes(outcomes) do
    outcomes
    |> Enum.map(fn o ->
      [
        Markdown.escape(o.name),
        if(o.heuristic, do: " (heuristic)", else: ""),
        feedback(o.feedback),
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
