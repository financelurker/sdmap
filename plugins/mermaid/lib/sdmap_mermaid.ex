# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMermaid do
  @moduledoc """
  Output `mermaid`: writes the UML diagrams of the map (see `SdmapUml`) as
  [Mermaid](https://mermaid.js.org) text.

  Files written:

    * `README.md`: every diagram in a ```` ```mermaid ```` block under a
      heading that names where it sits, in depth-first order. GitHub and
      GitLab draw such blocks when they show the file.
    * `diagrams/<name>-<id>.mmd`: each diagram on its own, for Mermaid tools
      and for embedding elsewhere. `<name>` is the diagram's name reduced to
      ASCII letters, digits and dashes; `<id>` is derived from the diagram's
      node, so names stay unique and stable from build to build.
    * `across.json`: the sequence diagrams by the element they start at,
      and the contracts that the flow of each crosses, also deeper than it
      shows (see `SdmapUml.sequences/4`). `sdmap` reads it to link the
      diagrams of the user's maps where a flow goes on in another.

  Class diagrams are Mermaid `classDiagram`s. Mermaid has no component or
  package diagrams, so those are `flowchart`s with subgraphs, and the text
  says so in a comment. After them comes a `sequenceDiagram` for each entry
  point of the map (an HTTP endpoint, a scheduled job, …), built from its
  `calls` links (see `SdmapUml.Sequence`).

  Last come the user interfaces (see `SdmapMermaid.Ui`): for each group of
  screens, its flow as a `stateDiagram-v2`, then each screen with its
  structure, interactions and diagnostics, and a table of the group's
  interactions with what they request and where they lead.

  At the end of `README.md`, each dataset lists what the entries do to its
  records, and each entry what it runs after (see `SdmapLifecycle.Report`).

  Names come from the analyzed software and are untrusted: inside the
  Mermaid text `SdmapUml.Mermaid` writes them as entity codes; in the
  Markdown headings every character that means something to Markdown or
  HTML is escaped.

  ## Views

  The diagrams are drawn once per view of the map (see the specification's
  `configuration.md`), each projected by `SdmapUml.View`: for a Spring
  application by default `augmented` (beans in place of their classes,
  framed by stereotype, and the highest abstraction of each class) and
  `code` (the classes as they are). With a single
  view the files are as described above; with several, each diagram's
  heading starts with its view, and its file is
  `diagrams/<view>/<name>-<id>.mmd`. Sequence diagrams are written once.

  ## Options

    * `sequence_depth`: how many levels of calls the sequence diagrams show
      below the entry method, an integer from 1 to #{20}; default 1.
    * `views`: the names of the views to draw, in this order; default all.
      A name that is not a view of the map is an error.
  """

  @behaviour SdmapSdk.Output

  alias SdmapLifecycle.Report
  alias SdmapSdk.Parallel

  @impl true
  def type, do: "mermaid"

  @impl true
  def sdk_version, do: "0.1.0"

  @max_depth 20

  @impl true
  def validate_options(options) do
    errors =
      for {key, value} <- Enum.sort(options), error = option_error(key, value), error != nil do
        {"/" <> key, error}
      end

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp option_error("sequence_depth", n) when is_integer(n) and n in 1..@max_depth, do: nil

  defp option_error("sequence_depth", _),
    do: "must be an integer from 1 to #{@max_depth}"

  defp option_error("views", [_ | _] = names) do
    cond do
      not Enum.all?(names, &(is_binary(&1) and &1 =~ ~r/\A[a-z][a-z0-9_-]{0,63}\z/)) ->
        "must be a list of view names"

      Enum.uniq(names) != names ->
        "must not name a view twice"

      true ->
        nil
    end
  end

  defp option_error("views", _), do: "must be a non-empty list of view names"

  defp option_error(_key, _value), do: "is not an option of the mermaid output"

  @impl true
  def render(input, options) do
    depth = Map.get(options, "sequence_depth", 1)

    with {:ok, views} <- views(input, options["views"]) do
      diagrams = input |> diagrams(views, depth) |> Enum.map(&Map.put(&1, :file, file_name(&1)))
      files = [{"across.json", across(diagrams)} | for(d <- diagrams, do: {d.file, d.text})]
      {:ok, [{"README.md", readme(input, diagrams)} | Enum.sort(files)]}
    end
  end

  # The diagrams of the views, the sequences and the user interfaces, drawn beside each
  # other.
  defp diagrams(input, views, depth) do
    beside = &Parallel.async(&1, input.shared)

    # What the diagrams of a view are built of needs nothing of the code.
    views = for view <- views, do: {view, beside.(fn -> in_view(input, view) end)}
    code = SdmapUml.Effects.code(input.elements, input.links, input.call_targets)
    sequences = beside.(fn -> SdmapUml.sequences(input.elements, input.links, depth, code) end)

    # Beans and other components that represent code list the contracts
    # and public operations of that code, from the full map.
    full = SdmapUml.Build.full(input.elements, input.links, code)
    shown = for {view, shown} <- views, do: {view, Parallel.await(shown)}
    single? = match?([_], views)

    drawn =
      for {view, shown} <- shown,
          do: beside.(fn -> view_diagrams(view, shown, full, single?) end)

    Enum.flat_map(drawn, &Parallel.await/1) ++
      Parallel.await(sequences) ++ SdmapMermaid.Ui.diagrams(input.elements, input.links)
  end

  # The sequence diagrams by their entry element (`entries`), and of each
  # whose flow crosses contracts, its entry's name and these contracts
  # (`sequences`): each as id, technology, name, concept, whether no
  # code of the map takes it on, and whether the flow reaches it
  # (`t:SdmapReach.Effects.happens/0`). `sdmap` reads it to link the diagrams of
  # the user's maps where a flow goes on in another.
  defp across(diagrams) do
    sequences = for %{type: :sequence_diagram} = d <- diagrams, do: d

    entries =
      sequences
      |> Enum.group_by(& &1.entry.id, & &1.file)
      |> Map.new(fn {id, files} -> {id, Enum.sort(files)} end)

    leaving =
      for %{leaves: [_ | _] = leaves} = d <- sequences, into: %{} do
        {d.file, %{"name" => d.entry.name, "leaves" => Enum.map(leaves, &leaf/1)}}
      end

    SdmapSpec.CanonicalJson.encode!(%{"entries" => entries, "sequences" => leaving})
  end

  defp leaf(%{contract: c, open: open, happens: happens}) do
    contract = c.attributes["contract"] || %{}
    [c.id, contract["technology"], c.name, contract["concept"], open, Atom.to_string(happens)]
  end

  # Only the third line of the README names the snapshots.
  @impl true
  def update_sources(input, _options, read) do
    with {:ok, readme} <- read.("README.md"),
         [title, blank, _generated, rest] <- String.split(readme, "\n", parts: 4) do
      {:ok, [{"README.md", [title, "\n", blank, "\n", generated(input.sources), rest]}]}
    else
      _ -> :render
    end
  end

  # Without views from the core (an older core), the code as it is.
  defp views(%{views: []} = input, nil) do
    layers = input.elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
    {:ok, [%{name: "code", layers: layers, abstractions: []}]}
  end

  defp views(input, nil), do: {:ok, input.views}

  defp views(input, names) do
    by_name = Map.new(input.views, &{&1.name, &1})

    case Enum.reject(names, &Map.has_key?(by_name, &1)) do
      [] ->
        {:ok, Enum.map(names, &by_name[&1])}

      unknown ->
        {:error,
         SdmapSdk.Diagnostic.error(
           :unknown_view,
           "option views names #{Enum.join(unknown, ", ")}, which the map has no view of",
           %{"pointer" => "/options/views"}
         )}
    end
  end

  defp in_view(input, view), do: SdmapUml.view(input.elements, input.links, view)

  defp view_diagrams(view, {elements, links}, full, single?) do
    diagrams = elements |> SdmapUml.diagrams(links, full) |> SdmapUml.mermaid()

    if single?,
      do: diagrams,
      else:
        for(
          d <- diagrams,
          do: %{d | node: view.name <> "/" <> d.node, path: [view.name | d.path]}
        )
        |> Enum.map(&Map.put(&1, :dir, view.name))
  end

  @slug_length 60

  defp file_name(diagram) do
    slug =
      diagram.path
      |> List.last()
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")
      |> String.slice(0, @slug_length)
      |> String.trim_trailing("-")

    id = binary_part(SdmapSpec.Id.digest(diagram.node), 0, 12)
    dir = if view = diagram[:dir], do: "diagrams/#{view}/", else: "diagrams/"
    if slug == "", do: "#{dir}#{id}.mmd", else: "#{dir}#{slug}-#{id}.mmd"
  end

  defp readme(input, diagrams) do
    [
      "# ",
      markdown(input.name),
      " — UML diagrams\n\n",
      generated(input.sources),
      if(diagrams == [], do: "\nThe map has no diagrams.\n", else: []),
      Enum.map(diagrams, &section/1),
      lifecycle(input)
    ]
  end

  # What the entries do to each dataset, and what each entry runs after.
  defp lifecycle(input) do
    access = Report.access(Map.new(input.elements, &{&1.id, &1}), input.links)

    for element <- Enum.sort_by(input.elements, &{&1.type, &1.key, &1.id}),
        section <- Report.sections(element, access) do
      note = if section.note, do: ["\n", markdown(section.note), "\n"], else: []
      # Not by its name, which others may have too, and which a shell may not take as it is.
      id = binary_part(element.id, 0, 8)
      items = Report.brief(section.items, "sdmap query impact #{id} --details")
      lines = Report.lines(items, &markdown/1, &named/1)

      [
        "\n## ",
        named(element),
        " › ",
        markdown(section.title),
        "\n\n",
        Enum.map(lines, &[&1, "\n"]),
        note
      ]
    end
  end

  defp named(%{attributes: %{"contract" => %{"technology" => technology}}, name: name}),
    do: "«#{markdown(technology)}» #{markdown(name)}"

  defp named(element), do: markdown(element.name)

  defp generated(sources) do
    [
      "Generated by Software Documentation Map from ",
      sources(sources),
      ". Each diagram is also a file of its own in `diagrams/`.\n"
    ]
  end

  defp sources([]), do: "no sources"

  defp sources(sources) do
    sources
    |> Enum.map(fn s ->
      [
        markdown(s.id),
        " (",
        markdown(s.type),
        ", ",
        markdown(Atom.to_string(s.mode)),
        ", snapshot `",
        hex(String.slice(s.snapshot, 0, 12)),
        "`)"
      ]
    end)
    |> Enum.intersperse("; ")
  end

  defp section(d) do
    [
      "\n## ",
      d.path |> Enum.map(&markdown/1) |> Enum.intersperse(" › "),
      "\n\n[",
      Path.basename(d.file),
      "](",
      d.file,
      ")\n\n```mermaid\n",
      d.text,
      if(String.ends_with?(d.text, "\n"), do: "", else: "\n"),
      "```\n",
      Map.get(d, :details, [])
    ]
  end

  # Snapshots are hex digests; anything else is dropped rather than put in
  # a code span.
  defp hex(text), do: String.replace(text, ~r/[^0-9a-f]/, "")

  defp markdown(text), do: SdmapMermaid.Markdown.escape(text)
end
