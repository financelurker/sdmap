# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmMermaid do
  @moduledoc """
  Output `mermaid`: writes the UML diagrams of the map (see `SdmUml`) as
  [Mermaid](https://mermaid.js.org) text.

  Files written:

    * `README.md`: every diagram in a ```` ```mermaid ```` block under a
      heading that names where it sits, in depth-first order. GitHub and
      GitLab draw such blocks when they show the file.
    * `diagrams/<name>-<id>.mmd`: each diagram on its own, for Mermaid tools
      and for embedding elsewhere. `<name>` is the diagram's name reduced to
      ASCII letters, digits and dashes; `<id>` is derived from the diagram's
      node, so names stay unique and stable from build to build.

  Class diagrams are Mermaid `classDiagram`s. Mermaid has no component or
  package diagrams, so those are `flowchart`s with subgraphs, and the text
  says so in a comment. After them comes a `sequenceDiagram` for each entry
  point of the map (an HTTP endpoint, a scheduled job, …), built from its
  `calls` links (see `SdmUml.Sequence`).

  Names come from the analyzed software and are untrusted: inside the
  Mermaid text `SdmUml.Mermaid` writes them as entity codes; in the
  Markdown headings every character that means something to Markdown or
  HTML is escaped. The map is already filtered to the output's
  `max_visibility`, so the diagrams show nothing beyond it.

  ## Views

  The diagrams are drawn once per view of the map (see the specification's
  `configuration.md`), each projected by `SdmUml.View`: for a Spring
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

  @behaviour SdmSdk.Output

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
      single? = length(views) == 1

      diagrams =
        views
        |> Enum.flat_map(&view_diagrams(input, &1, single?))
        |> Enum.concat(SdmUml.sequences(input.elements, input.links, depth))
        |> Enum.map(&Map.put(&1, :file, file_name(&1)))

      files = for d <- diagrams, do: {d.file, d.text}
      {:ok, [{"README.md", readme(input, diagrams)} | Enum.sort(files)]}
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
         SdmSdk.Diagnostic.error(
           :unknown_view,
           "option views names #{Enum.join(unknown, ", ")}, which the map has no view of",
           %{"pointer" => "/options/views"}
         )}
    end
  end

  defp view_diagrams(input, view, single?) do
    {elements, links} = SdmUml.view(input.elements, input.links, view)
    # Beans and other components that represent code list the contracts
    # and public operations of that code, from the full map.
    diagrams =
      elements |> SdmUml.diagrams(links, {input.elements, input.links}) |> SdmUml.mermaid()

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

    id = binary_part(SdmSpec.Id.digest(diagram.node), 0, 12)
    dir = if view = diagram[:dir], do: "diagrams/#{view}/", else: "diagrams/"
    if slug == "", do: "#{dir}#{id}.mmd", else: "#{dir}#{slug}-#{id}.mmd"
  end

  defp readme(input, diagrams) do
    [
      "# ",
      markdown(input.name),
      " — UML diagrams\n\n",
      "Generated by Software Documentation Map from ",
      sources(input.sources),
      ". Each diagram is also a file of its own in `diagrams/`.\n",
      if(diagrams == [], do: "\nThe map has no diagrams.\n", else: []),
      Enum.map(diagrams, &section/1)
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
      "```\n"
    ]
  end

  # Snapshots are hex digests; anything else is dropped rather than put in
  # a code span.
  defp hex(text), do: String.replace(text, ~r/[^0-9a-f]/, "")

  # Escapes text for Markdown inside a line that starts with other text:
  # the characters of emphasis, code, links, images, tables, headings and
  # strikethrough with a backslash, `<`, `>` and `&` as HTML entities, line
  # breaks and other control characters as spaces, so untrusted names cannot
  # add links, HTML, code or new blocks.
  defp markdown(text) do
    text
    |> String.replace_invalid()
    |> String.to_charlist()
    |> Enum.map(&escape_char/1)
    |> IO.iodata_to_binary()
  end

  defp escape_char(?<), do: "&lt;"
  defp escape_char(?>), do: "&gt;"
  defp escape_char(?&), do: "&amp;"
  defp escape_char(c) when c < 0x20 or c == 0x7F or c in 0x80..0x9F, do: " "
  defp escape_char(c) when c in ~c"\\`*_{}[]()#+!|~", do: [?\\, c]
  defp escape_char(c), do: <<c::utf8>>
end
