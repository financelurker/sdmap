# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmHtmlAnalyzer.Analyzer do
  @moduledoc """
  Analyzer `html`: adds the user interfaces that the HTML documents and
  templates of each artifact describe, as the specification's "User
  interfaces" defines them (`spec/docs/data-model.md`), to the map of each
  artifact the `jar` analyzer found. It runs after `spring`, if that runs,
  so that the dialects it hosts can read what `spring` found.

  ## Documents

  It reads every file ending in `.html` or `.htm` below the artifact's
  classpath root (`BOOT-INF/classes/`, `WEB-INF/classes/`, or the JAR's
  root) and, in a WAR, the files of the web application outside
  `WEB-INF/` and `META-INF/`. An EAR has none; libraries bundled in the
  artifact (such as WebJars in `BOOT-INF/lib/`) are not opened. A
  document's key is its path below the classpath root, or `/` and its path
  in the WAR, as for the `spring` analyzer's `template`. Files whose key
  matches a pattern of the option `exclude` are left out. Each document
  is parsed with `SdmHtml`; nothing is executed or loaded.

  ## What it adds

    * a `screen` for each document (`ui.kind` `page`, `label` from its
      `<title>`), which `represents` the `template` or `resource_file`
      of the same key if the map has one;
    * an `area` for each `form` (`form`), `nav` (`navigation`), `menu`,
      `dialog`, and element with the role `navigation`, `menu`,
      `menubar`, `toolbar` or `dialog`, within the nearest area above it;
    * a `ui_element` for each link (`a` or `area` with `href`), button
      (`button`, `input` of type `submit`, `image`, `button`, `reset`),
      field (other `input`s except `hidden`, `textarea`), `select`,
      `checkbox` and `radio`, and each node that a dialect names;
    * for each request a link or form sends to a path of the application
      (`/…`): the `interaction` of the technology `web` that it offers
      (`offers`), and a `requests` link to the `http` operation, which is
      created only if the map does not have it. A form sends through each
      of its submit buttons (with their `formaction` and `formmethod`),
      or through itself if it has none; a hidden `_method` input makes a
      POST a PUT, PATCH or DELETE. A URL of another host is only
      requested, in that host's namespace;
    * `embedded_code` for `<script>`, `<style>`, stylesheet links,
      `on…` and `style` attributes and `javascript:` URLs, with
      positions only, never the code;
    * `diagnostics`: `malformed_markup` and `limit_exceeded` from the
      parser (the parser's code as `detail`), `script_not_analyzed`,
      `style_not_analyzed`, `external_resource`, `unresolved_address`
      (a relative URL, or a form without `action`, which sends to the
      page's own URL that the document does not know), and
      `unknown_dialect_attribute`.

  The namespace of the interactions and of the application's own
  operations is the namespace of the `http` operations the artifact
  exposes (an `exposes` link leads to them), one offer per namespace;
  without such operations it is `null`.

  ## Dialects

  Dialects of the language `html` (`SdmSdk.Dialect`) get each document's
  tree, an `SdmHtml.Document`; a node reference is the node's `id`, its
  index in document order. Their offers, addresses (`:replaces` stands
  for the node's own request from the markup, and for a form, the request
  of its submit buttons without `formaction`), field bindings (local
  names), marks and diagnostics become part of the elements above; their
  enrichments and warnings are passed on. An attribute with a prefix of a
  dialect that recognized nothing in the document (it did not apply or
  failed) is reported as `unknown_dialect_attribute`.

  Warnings: `skipped_entry` for a file that cannot be read,
  `invalid_jar`, those of the dialects and `SdmSdk.Ui.contribute/4`.

  ## Options

    * `exclude`: glob patterns (`SdmHtmlAnalyzer.Glob`) of document keys
      to leave out, such as third-party resources (default
      `["**/webjars/**"]`; a list given here replaces it)
    * `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio`
      override the limits of `SdmJavaArchive.Zip`
  """

  @behaviour SdmSdk.Analyzer

  alias SdmHtmlAnalyzer.{Glob, Page}
  alias SdmJavaArchive.Zip
  alias SdmSdk.{Analyzer.Contribution, Diagnostic, Element, Enrichment, Link, Ui}
  alias SdmSdk.Dialect.{Context, Document}

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)
  @default_exclude ["**/webjars/**"]

  @impl true
  def type, do: "html"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def runs_after, do: ["spring"]

  @doc """
  Applies if the map has an HTML file of an artifact: a `template` or
  `resource_file` with the media type `text/html`.
  """
  @impl true
  def applies?(input) do
    Enum.any?(input.elements, fn e ->
      e.type in ["template", "resource_file"] and e.attributes["media_type"] == "text/html"
    end)
  end

  @impl true
  def validate_options(options) do
    errors =
      for {key, value} <- Enum.sort(options),
          error <- option_error(key, value),
          do: error

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp option_error(key, value) when key in @limit_keys do
    if is_integer(value) and value > 0, do: [], else: [{"/" <> key, "must be a positive integer"}]
  end

  defp option_error("exclude", value) when is_list(value) do
    for {pattern, i} <- Enum.with_index(value),
        not Glob.valid?(pattern),
        do:
          {"/exclude/#{i}",
           "must be a relative path pattern without `..` or `\\`, such as **/webjars/**"}
  end

  defp option_error("exclude", _value),
    do: [{"/exclude", "must be a list of path patterns, such as [\"**/webjars/**\"]"}]

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the html analyzer"}]

  @impl true
  def analyze(input) do
    {exclude, limit_options} = Map.pop(input.options, "exclude", @default_exclude)

    limits =
      Map.merge(
        Zip.default_limits(),
        Map.new(limit_options, fn {k, v} -> {String.to_existing_atom(k), v} end)
      )

    by_id = Map.new(input.elements, &{&1.id, &1})
    {dialects, dialect_warnings} = SdmSdk.Dialect.order(input.dialects)
    dialects = Enum.filter(dialects, fn {m, _} -> m.language() == "html" end)
    context = Context.new(input.elements, input.links)
    namespaces = namespaces(input)

    artifacts =
      for e <- input.elements, e.type == "artifact", into: %{}, do: {e.source, e}

    run = %{
      exclude: exclude,
      limits: limits,
      dialects: dialects,
      context: context,
      read: input.read
    }

    results =
      for source <- input.sources,
          source.type == "jar",
          artifact = artifacts[source.id],
          artifact != nil,
          artifact.attributes["layout"] != "ear" do
        analyze_artifact(artifact, Map.get(namespaces, artifact.source, [nil]), run)
      end

    pages = Enum.flat_map(results, & &1.pages)

    represents =
      for page <- pages,
          screen <- page.elements,
          screen.type == "screen",
          target <- represented(screen, by_id),
          do: Link.new("represents", screen.id, target)

    # Operations the map has are only linked: what their analyzer recorded
    # about them stays as it is.
    page_elements =
      for page <- pages,
          e <- page.elements,
          not (e.type == "operation" and Map.has_key?(by_id, e.id)),
          do: e

    {elements, links, ui_enrichments, ui_warnings} =
      Ui.contribute(
        page_elements,
        Enum.flat_map(pages, & &1.links) ++ represents,
        by_id,
        input.links
      )

    {enrichments, enrichment_warnings} =
      merge_enrichments(ui_enrichments ++ Enum.flat_map(pages, & &1.enrichments), by_id)

    {:ok,
     %Contribution{
       elements: elements,
       links: links,
       enrichments: enrichments,
       diagnostics:
         dialect_warnings ++
           Enum.flat_map(results, & &1.diagnostics) ++
           (pages |> Enum.flat_map(& &1.warnings) |> Enum.uniq()) ++
           ui_warnings ++ enrichment_warnings
     }}
  end

  # The namespaces of the http operations that each source's code exposes.
  defp namespaces(input) do
    exposed = for l <- input.links, l.type == "exposes", into: MapSet.new(), do: l.to

    input.elements
    |> Enum.filter(fn e ->
      e.type == "operation" and MapSet.member?(exposed, e.id) and
        e.attributes["contract"]["technology"] == "http"
    end)
    |> Enum.group_by(& &1.source, & &1.attributes["contract"]["namespace"])
    |> Map.new(fn {source, ns} -> {source, ns |> Enum.uniq() |> Enum.sort_by(&(&1 || ""))} end)
  end

  defp represented(screen, by_id) do
    for type <- ["template", "resource_file"],
        id = Element.new(type, screen.source, screen.key).id,
        Map.has_key?(by_id, id),
        do: id
  end

  defp analyze_artifact(artifact, namespaces, run) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    with {:ok, bytes} <- run.read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes, run.limits) do
      documents =
        for e <- entries,
            key = key(artifact, e.name),
            key != nil,
            html?(e.name),
            not Enum.any?(run.exclude, &Glob.match?(&1, String.trim_leading(key, "/"))),
            do: {key, e}

      {pages, problems} =
        documents
        |> Enum.sort()
        |> Enum.map(fn {key, entry} ->
          page(artifact, key, entry, bytes, namespaces, run, loc)
        end)
        |> Enum.split_with(&is_map/1)

      %{pages: pages, diagnostics: Enum.map(problems, fn {:error, d} -> d end)}
    else
      {:error, reason} when is_atom(reason) ->
        %{
          pages: [],
          diagnostics: [Diagnostic.error(:invalid_jar, "cannot read the JAR: #{reason}", loc)]
        }

      {:error, %Diagnostic{} = d} ->
        %{pages: [], diagnostics: [d]}
    end
  end

  defp html?(name), do: String.downcase(Path.extname(name)) in [".html", ".htm"]

  # A document's key, as for the spring analyzer's templates, or `nil`
  # for a file that is no document of the artifact's own.
  defp key(artifact, name) do
    case artifact.attributes["layout"] do
      "spring-boot" ->
        below(name, "BOOT-INF/classes/")

      "war" ->
        cond do
          String.starts_with?(name, "WEB-INF/classes/") -> below(name, "WEB-INF/classes/")
          String.starts_with?(name, ["WEB-INF/", "META-INF/"]) -> nil
          true -> "/" <> name
        end

      _ ->
        name
    end
  end

  defp below(name, root) do
    if String.starts_with?(name, root), do: String.replace_prefix(name, root, "")
  end

  defp page(artifact, key, entry, bytes, namespaces, run, loc) do
    case Zip.read(bytes, entry) do
      {:ok, content} ->
        case SdmHtml.parse(content) do
          {:ok, tree} ->
            document = %Document{
              language: "html",
              source: artifact.source,
              item: "artifact",
              path: entry.name,
              artifact: artifact,
              tree: tree
            }

            {results, warnings} = SdmSdk.Dialect.run(run.dialects, document, run.context)

            built =
              Page.build(%Page{
                artifact: artifact,
                key: key,
                path: entry.name,
                bytes: content,
                tree: tree,
                results: results,
                dialects: run.dialects,
                namespaces: namespaces
              })

            %{built | warnings: warnings ++ built.warnings}

          {:error, d} ->
            Page.unparsed(artifact, key, entry.name, d.code)
        end

      {:error, reason} ->
        {:error,
         Diagnostic.warning(
           :skipped_entry,
           "skipped an entry: #{reason}",
           Map.put(loc, "entry", entry.name)
         )}
    end
  end

  # Enrichments by element, of elements the map has, with attributes it
  # does not have yet; where two disagree, the smallest value is kept.
  defp merge_enrichments(enrichments, by_id) do
    enrichments
    |> Enum.group_by(& &1.element)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.flat_map_reduce([], fn {id, list}, warnings ->
      {enrichments, more} = merge_enrichment(id, list, by_id[id])
      {enrichments, warnings ++ more}
    end)
  end

  defp merge_enrichment(id, _list, nil),
    do: {[], [enrichment_warning(id, "an element the map does not have")]}

  defp merge_enrichment(id, list, element) do
    {attributes, conflicts} = merge_attributes(list, element)
    layers = (list |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()) -- element.layers

    if layers == [] and attributes == %{},
      do: {[], conflict_warnings(id, conflicts)},
      else:
        {[Enrichment.new(id, layers: layers, attributes: attributes)],
         conflict_warnings(id, conflicts)}
  end

  defp conflict_warnings(_id, []), do: []

  defp conflict_warnings(id, conflicts),
    do: [enrichment_warning(id, "#{Enum.join(conflicts, ", ")} with other values")]

  defp merge_attributes(list, element) do
    list
    |> Enum.flat_map(&Map.to_list(&1.attributes))
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.reduce({%{}, []}, fn {key, values}, {acc, conflicts} ->
      values = Enum.uniq(values)

      cond do
        Map.has_key?(element.attributes, key) -> {acc, conflicts ++ [key]}
        length(values) > 1 -> {Map.put(acc, key, Enum.min(values)), conflicts ++ [key]}
        true -> {Map.put(acc, key, hd(values)), conflicts}
      end
    end)
  end

  defp enrichment_warning(id, what) do
    Diagnostic.warning(
      :conflicting_enrichment,
      "Dialects enrich #{what}; it is left out or the smallest value is kept",
      %{"element" => id}
    )
  end
end
