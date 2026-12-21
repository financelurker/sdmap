# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtmlAnalyzer.Analyzer do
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
  is parsed with `SdmapHtml`; nothing is executed or loaded.

  ## What it adds

    * a `screen` for each document (`ui.kind` `page`, `label` from its
      `<title>`), which `represents` the `template` or `resource_file`
      of the same key if the map has one; a text with bytes that could
      not be decoded (U+FFFD) gives no label, of any element;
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
      positions only, never the code; an element with a handler of an
      event that a human causes (`onclick`, `onchange`, `onsubmit` …)
      that is nothing else is a `ui_element` of the kind `element`, so
      that the `js` analyzer can attach what the handler offers to it;
    * `diagnostics`: `malformed_markup` and `limit_exceeded` from the
      parser (the parser's code as `detail`), `script_not_analyzed` and
      `style_not_analyzed` (only if the build has no analyzer of the
      code's language, such as `js`: that one reports what it cannot
      analyze), `external_resource`, `unresolved_address`
      (a relative URL, or a form without `action`, which sends to the
      page's own URL that the document does not know),
      `unknown_dialect_attribute` and `unresolved_fragment`.

  The namespace of the interactions and of the application's own
  operations is the namespace of the `http` operations the artifact
  exposes (an `exposes` link leads to them), one offer per namespace;
  without such operations it is `null`.

  ## Dialects

  Dialects of the language `html` (`SdmapSdk.Dialect`) get each document's
  tree, an `SdmapHtml.Document`; a node reference is the node's `id`, its
  index in document order. Their offers, addresses (`:replaces` stands
  for the node's own request from the markup, and for a form, the request
  of its submit buttons without `formaction`, which then send no request
  of their own; a node whose address a dialect reports as
  `unresolved_address` sends none from the markup either), field
  bindings (local names), marks and diagnostics become part of the
  elements above; the hints of offers and addresses (`event`, `target`,
  `swap`) become attributes of the `offers` links, and an address that
  is no offer (`offer: false`, such as a request htmx sends when the
  page loads) is only requested; their enrichments and warnings are
  passed on. The label a mark gives an element inside a link or button
  stands for that element's text in the link's or button's label.

  Fragments that dialects name become shared areas
  (`SdmapSdk.Ui.shared_area/5`, keyed by the document's key and the
  fragment's name), with the elements below them; a page shows a
  fragment it defines where it is, so the screen or area around it
  `includes` it. A fragment document (one that a dialect says only
  defines fragments, such as a layout) has no screen: what is outside
  its fragments is never shown and is left out, and what belongs to the
  document as a whole (such as parser diagnostics) is recorded at its
  first fragment. Each of its fragments `represents` its file. Includes become
  `includes` links from the screen or area that shows them (the one
  around the node for `:replace`, the node's own for `:insert`) to the
  shared area, conditional only if every such include is; an include of
  a fragment that no document of the artifact defines is the diagnostic
  `unresolved_fragment`. A dialect may first rebuild a document's tree as
  its template engine does (`SdmapSdk.Dialect.expand/3`), such as by
  copying in a fragment that is called with constant arguments; every
  dialect then reads the new tree, and what was copied in is located in
  the file it comes from (`SdmapHtml.Element` `origin`). Dialects read other files of the artifact
  through the document's `read` function. An attribute with a prefix of a
  dialect that recognized nothing in the document (it did not apply or
  failed) is reported as `unknown_dialect_attribute`.

  Warnings: `skipped_entry` for a file that cannot be read,
  `invalid_jar`, those of the dialects and `SdmapSdk.Ui.contribute/4`.

  ## Options

    * `exclude`: glob patterns (`SdmapHtmlAnalyzer.Glob`) of document keys
      to leave out, such as third-party resources (default
      `["**/webjars/**"]`; a list given here replaces it)
    * `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio`
      override the limits of `SdmapJavaArchive.Zip`
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapHtmlAnalyzer.{Glob, Page}
  alias SdmapJavaArchive.Zip
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Enrichment, Link, Ui}
  alias SdmapSdk.Dialect.{Context, Document, Result}

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)
  @default_exclude ["**/webjars/**"]

  @impl true
  def type, do: "html"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "area",
      "carries:web",
      "includes",
      "interaction:web",
      "offers:web",
      "operation:http",
      "presents",
      "represents",
      "requests:http",
      "screen",
      "ui_element"
    ]

  @doc "Reads the templates and resource files that a framework found, and what its code exposes."
  @impl true
  def reads,
    do: [
      "artifact",
      "unit",
      "data_type",
      "exposes:http",
      "library",
      "function",
      "function.spring",
      "operation:http",
      "resource_file",
      "template"
    ]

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
    {dialects, dialect_warnings} = SdmapSdk.Dialect.order(input.dialects)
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
      read: input.read,
      analyzers: input.analyzers,
      progress: input.progress
    }

    sources =
      Enum.filter(input.sources, fn source ->
        artifact = artifacts[source.id]
        source.type == "jar" and artifact != nil and artifact.attributes["layout"] != "ear"
      end)

    results =
      SdmapSdk.Analyzer.map_nested(input, sources, "sources", & &1.id, fn source, input ->
        artifact = artifacts[source.id]
        namespaces = Map.get(namespaces, artifact.source, [nil])
        analyze_artifact(artifact, namespaces, %{run | progress: input.progress})
      end)

    pages = Enum.flat_map(results, & &1.pages)

    represents =
      for page <- pages,
          from <- representers(page),
          target <- represented(from, by_id),
          do: Link.new("represents", from.id, target)

    {pages, include_links} = resolve_includes(pages, by_id)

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
        pages
        |> Enum.flat_map(& &1.links)
        |> Enum.filter(&known_information?(&1, by_id))
        |> Ui.join_information()
        |> Kernel.++(represents ++ include_links),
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

  # A `presents` or `carries` link of a dialect leads to a class or data
  # type of the map; others are left out.
  defp known_information?(%Link{type: type, to: to}, by_id) when type in ["presents", "carries"],
    do: match?(%Element{type: t} when t in ["unit", "data_type"], by_id[to])

  defp known_information?(_link, _by_id), do: true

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

  # What represents a page's file: its screen, or each fragment of a
  # fragment document.
  defp representers(%{representative: nil}), do: []

  defp representers(%{representative: %{type: "area"} = first} = page) do
    shared = MapSet.new(page.shared)
    [first | for(e <- page.elements, e.id != first.id, MapSet.member?(shared, e.id), do: e)]
  end

  defp representers(page), do: [page.representative]

  # The file that a page's screen, or a fragment of a fragment document,
  # represents: the template or resource of the document's key.
  defp represented(element, by_id) do
    key = if element.type == "screen", do: element.key, else: shared_document(element.key)

    for type <- ["template", "resource_file"],
        id = Element.new(type, element.source, key).id,
        Map.has_key?(by_id, id),
        do: id
  end

  # The key of the document that defines a shared area.
  defp shared_document(key) do
    [document | _] = String.split(key, " > ", parts: 2)
    document
  end

  # Includes of shared areas that a page of the artifact or the map
  # defines become `includes` links, one for each screen or area and
  # area, conditional only if every include is; the others become
  # `unresolved_fragment` diagnostics of the screen or area that includes.
  defp resolve_includes(pages, by_id) do
    shared = pages |> Enum.flat_map(& &1.shared) |> MapSet.new()
    includes = Enum.flat_map(pages, & &1.includes)

    {known, unknown} =
      Enum.split_with(includes, &(MapSet.member?(shared, &1.to) or Map.has_key?(by_id, &1.to)))

    links =
      known
      |> Enum.group_by(&{&1.from.id, &1.to})
      |> Enum.sort()
      |> Enum.map(fn {{from, to}, list} ->
        Ui.includes(from, to, conditional: Enum.all?(list, & &1.conditional))
      end)

    missing = Enum.group_by(unknown, & &1.from.id, & &1.unresolved)

    pages =
      Enum.map(pages, fn page ->
        %{page | elements: Enum.map(page.elements, &add_diagnostics(&1, missing))}
      end)

    {pages, links}
  end

  defp add_diagnostics(element, missing) do
    case Map.get(missing, element.id) do
      nil ->
        element

      more ->
        all = Ui.diagnostics(Map.get(element.attributes, "diagnostics", []) ++ more)
        %{element | attributes: Map.put(element.attributes, "diagnostics", all)}
    end
  end

  defp analyze_artifact(artifact, namespaces, run) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    with {:ok, bytes} <- run.read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes, run.limits) do
      run = Map.put(run, :read_file, reader(bytes, entries))

      documents =
        for e <- entries,
            key = key(artifact, e.name),
            key != nil,
            html?(e.name),
            not Enum.any?(run.exclude, &Glob.match?(&1, String.trim_leading(key, "/"))),
            do: {key, e}

      total = length(documents)

      {pages, problems} =
        documents
        |> Enum.sort()
        |> Enum.with_index(1)
        |> Enum.map(fn {{key, entry}, done} ->
          page = page(artifact, key, entry, bytes, namespaces, run, loc)
          run.progress.(done, total, "templates")
          page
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

  # Reads another file of the artifact, for dialects, within the limits
  # that `entries` were read with.
  defp reader(bytes, entries) do
    by_name = Map.new(entries, &{&1.name, &1})

    fn name ->
      case Map.fetch(by_name, name) do
        {:ok, entry} -> Zip.read(bytes, entry)
        :error -> {:error, :not_found}
      end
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
        # A template engine may read `/>` as closing every element.
        closing =
          if SdmapSdk.Dialect.self_closing?(run.dialects, "html", key, run.context),
            do: :all,
            else: :void

        case SdmapHtml.parse(content, self_closing: closing) do
          {:ok, tree} ->
            document = %Document{
              language: "html",
              source: artifact.source,
              item: "artifact",
              path: entry.name,
              key: key,
              artifact: artifact,
              tree: tree,
              read: run.read_file
            }

            {document, expanded, expand_warnings} =
              SdmapSdk.Dialect.expand(run.dialects, document, run.context)

            {results, warnings} = SdmapSdk.Dialect.run(run.dialects, document, run.context)

            built =
              Page.build(%Page{
                artifact: artifact,
                key: key,
                path: entry.name,
                bytes: content,
                tree: document.tree,
                results: with_expanded(results, expanded),
                dialects: run.dialects,
                namespaces: namespaces,
                analyzers: run.analyzers,
                origins: origins(document.tree, run.read_file)
              })

            %{built | warnings: expand_warnings ++ warnings ++ built.warnings}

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

  # The diagnostics of a dialect's expansion join its result.
  defp with_expanded(results, expanded) do
    Enum.map(results, fn {type, result} ->
      case List.keyfind(expanded, type, 0) do
        {_, [_ | _] = ds} ->
          {type, Result.sort(%{result | diagnostics: result.diagnostics ++ ds})}

        _ ->
          {type, result}
      end
    end)
  end

  # The bytes of the files that expanded elements were copied from.
  defp origins(tree, read) do
    paths =
      for %SdmapHtml.Element{origin: path} when is_binary(path) <- SdmapHtml.Tree.nodes(tree),
          do: path

    for path <- Enum.uniq(paths), {:ok, bytes} <- [read.(path)], into: %{}, do: {path, bytes}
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
