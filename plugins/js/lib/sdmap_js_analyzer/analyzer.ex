# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer.Analyzer do
  @moduledoc """
  Analyzer `js`: reads the JavaScript that earlier analyzers (such as
  `html`) marked as `embedded_code` of the language `js`, and adds what
  it offers to the map (`spec/docs/data-model.md`, "JavaScript in HTML").
  It runs after `html`, if that runs.

  ## What it reads

  In this version, the code of event handlers (`handler`: an `on…`
  attribute or the `href` of a `javascript:` URL), as a list of
  statements (`SdmapJsAnalyzer.Handler`). The code is read from the file
  of the artifact that the entry names, at its offset: in an HTML
  document, as the value of the attribute there, with character
  references decoded (`SdmapHtml`), and without the `javascript:` scheme.
  It is parsed with `SdmapJs`, never run.

  Scripts (`script`, `external_script`) are imperative code, which it
  does not read: each is a `script_not_analyzed` diagnostic. Of the
  page's own scripts (`script`) it only reads which functions they
  declare at their top level (`SdmapJs.declared_functions/2`).

  ## What it adds

  For the element that holds a handler:

    * for a call of a function of the page, such as
      `confirmDelete(this.dataset.id)`: the `web` interaction
      `script confirmDelete` (`SdmapSdk.Ui.script_address/1`), which the
      element `offers`. If a script of the page declares the function
      (a script of the topmost screen or area above the element, or of
      the areas in it, also one that a dialect copied in from another
      file), the address names the file that declares it,
      `script confirmDelete in templates/owners/ownerDetails.html`
      (`SdmapSdk.Ui.script_address/2`): the key of the map's `template` or
      `resource_file` with that `path`, else the path in the artifact.
      Where several scripts declare it, the last wins, with the scripts
      in the order of their holders' keys. Not if the element, or one inside it, already
      offers an interaction (the markup's link or submit, which the
      handler goes with), unless the handler cancels it (`return false`,
      `event.preventDefault()`);
    * for a navigation to a constant path of the application
      (`location.href = '/owners/new'`, `location.assign(…)`,
      `window.open(…)`): the `web` interaction `GET` and that path, which
      the element `offers`, and a `requests` link to the `http` operation,
      which is created only if the map does not have it. A URL of another
      host is only requested, in that host's namespace; any other URL is
      an `unresolved_address` diagnostic;
    * the `offers` links have the handler's event as `event` (`click`
      for `onclick` and for a `javascript:` URL);
    * `script_not_analyzed` (with the attribute's name as `detail`) for a
      handler that it cannot read, or that does more than the above and
      calls of browser objects.

  The namespace of the interactions and operations of the application is
  the namespace of the `http` operations the artifact exposes, one offer
  per namespace, `null` without any, as for the `html` analyzer.
  Diagnostics are added to the nearest screen or area of the element
  (`SdmapSdk.Ui.contribute/4`).

  Warnings: `invalid_jar` and `skipped_entry` for files it cannot read,
  and those of `SdmapSdk.Ui.contribute/4`.

  ## Options

    * `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio`
      override the limits of `SdmapJavaArchive.Zip`
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapHtml.Url
  alias SdmapJavaArchive.Zip
  alias SdmapJsAnalyzer.Handler
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link, Ui}
  alias SdmapSpec.Contract

  @analyzer "js"
  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)
  @states ~w(screen area)

  @impl true
  def type, do: @analyzer

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "area.diagnostics",
      "interaction:web",
      "offers:web",
      "operation:http",
      "requests:http",
      "screen.diagnostics"
    ]

  @doc """
  Reads the screens and UI elements, with their embedded code, that the
  analyzer of a markup language found.
  """
  @impl true
  def reads,
    do: [
      "area",
      "artifact",
      "exposes:http",
      "interaction:web",
      "offers:web",
      "operation:http",
      "screen",
      "template",
      "ui_element"
    ]

  @doc "Applies if an element of the map holds code of the language `js`."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &(js_code(&1) != []))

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

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the js analyzer"}]

  @impl true
  def analyze(input) do
    limits =
      Map.merge(
        Zip.default_limits(),
        Map.new(input.options, fn {k, v} -> {String.to_existing_atom(k), v} end)
      )

    by_id = Map.new(input.elements, &{&1.id, &1})

    ctx = %{
      by_id: by_id,
      offered: offered(input),
      children: children(input.elements),
      namespaces: namespaces(input),
      file_keys: file_keys(input.elements)
    }

    holders =
      input.elements
      |> Enum.filter(&(js_code(&1) != []))
      |> Enum.group_by(& &1.source)

    artifacts = for e <- input.elements, e.type == "artifact", into: %{}, do: {e.source, e}

    sources =
      Enum.filter(input.sources, &(Map.get(holders, &1.id, []) != [] and artifacts[&1.id] != nil))

    results =
      SdmapSdk.Analyzer.map_nested(input, sources, "sources", & &1.id, fn source, input ->
        analyze_source(
          artifacts[source.id],
          Map.fetch!(holders, source.id),
          input.read,
          limits,
          Map.put(ctx, :progress, input.progress)
        )
      end)

    found = Enum.flat_map(results, & &1.found)

    elements =
      for {:element, e} <- found,
          not (e.type == "operation" and Map.has_key?(by_id, e.id)),
          do: e

    links = for {:link, l} <- found, do: l

    {elements, links, enrichments, warnings} =
      Ui.contribute(elements ++ diagnosed(found, by_id), links, by_id, input.links)

    {:ok,
     %Contribution{
       elements: elements,
       links: links,
       enrichments: enrichments,
       diagnostics: Enum.flat_map(results, & &1.warnings) ++ warnings
     }}
  end

  # The items of one script, reported as `done` of `total` scripts.
  defp script(entry, holder, artifact, files, namespaces, ctx, {done, total}) do
    items = entry(entry, holder, artifact, files, namespaces, ctx)
    ctx.progress.(done, total, "scripts")
    items
  end

  # The js entries of an element's `embedded_code`.
  defp js_code(element) do
    case element.attributes["embedded_code"] do
      list when is_list(list) -> Enum.filter(list, &(&1["language"] == "js"))
      _ -> []
    end
  end

  # The key of the map's document of each path in the artifact.
  defp file_keys(elements) do
    for e <- elements,
        e.type in ["template", "resource_file"],
        path = e.attributes["path"],
        is_binary(path),
        reduce: %{} do
      acc -> Map.update(acc, {e.source, path}, e.key, &min(&1, e.key))
    end
  end

  # The elements that offer an interaction already.
  defp offered(input) do
    for l <- input.links, l.type == "offers", into: MapSet.new(), do: l.from
  end

  defp children(elements) do
    elements
    |> Enum.filter(&(&1.parent != nil))
    |> Enum.group_by(& &1.parent, & &1.id)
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

  ## One artifact

  defp analyze_source(artifact, holders, read, limits, ctx) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    with {:ok, bytes} <- read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes, limits) do
      by_name = Map.new(entries, &{&1.name, &1})
      paths = for h <- holders, e <- js_code(h), uniq: true, do: e["path"]

      {files, warnings} =
        paths
        |> Enum.sort()
        |> Enum.map(&file(&1, by_name, bytes, loc))
        |> Enum.unzip()

      files = Map.new(files)
      namespaces = Map.get(ctx.namespaces, artifact.source, [nil])

      ctx = Map.put(ctx, :declared, declared(holders, artifact, files, ctx))

      scripts =
        for holder <- Enum.sort_by(holders, & &1.id),
            entry <- js_code(holder),
            do: {holder, entry}

      total = length(scripts)

      found =
        for {{holder, entry}, done} <- Enum.with_index(scripts, 1),
            item <- script(entry, holder, artifact, files, namespaces, ctx, {done, total}),
            do: item

      %{found: found, warnings: Enum.reject(warnings, &is_nil/1)}
    else
      {:error, reason} when is_atom(reason) ->
        %{
          found: [],
          warnings: [Diagnostic.error(:invalid_jar, "cannot read the JAR: #{reason}", loc)]
        }

      {:error, %Diagnostic{} = d} ->
        %{found: [], warnings: [d]}
    end
  end

  # The bytes of a file of the artifact and, for an HTML document, its
  # parsed tree.
  defp file(path, by_name, bytes, loc) do
    with {:ok, entry} <- Map.fetch(by_name, path),
         {:ok, content} <- Zip.read(bytes, entry) do
      tree =
        case SdmapHtml.parse(content) do
          {:ok, tree} -> tree
          {:error, _} -> nil
        end

      {{path, {content, tree}}, nil}
    else
      :error ->
        {{path, nil}, skipped(path, "the file is not in the artifact", loc)}

      {:error, reason} ->
        {{path, nil}, skipped(path, to_string(reason), loc)}
    end
  end

  defp skipped(path, reason, loc),
    do:
      Diagnostic.warning(
        :skipped_entry,
        "skipped an entry: #{reason}",
        Map.put(loc, "entry", path)
      )

  # The functions that the page's own scripts declare, by the id of the
  # topmost screen or area above each script: the key of the file that
  # declares each name. Scripts are taken in the order of their holders'
  # keys (the screen first), each in its order; a later declaration of a
  # name wins, as in the browser.
  defp declared(holders, artifact, files, ctx) do
    for holder <- Enum.sort_by(holders, & &1.key),
        %{"kind" => "script"} = entry <- js_code(holder),
        {:ok, code} <- [code(entry, files[entry["path"]])],
        {:ok, names} <- [SdmapJs.declared_functions(code)],
        file = Map.get(ctx.file_keys, {artifact.source, entry["path"]}, entry["path"]),
        name <- names,
        reduce: %{} do
      acc -> Map.update(acc, page(holder, ctx), %{name => file}, &Map.put(&1, name, file))
    end
  end

  # The id of the topmost screen or area at or above an element, or nil.
  defp page(element, ctx) do
    case state(element, ctx) do
      nil -> nil
      s -> if state(ctx.by_id[s.parent], ctx), do: page(ctx.by_id[s.parent], ctx), else: s.id
    end
  end

  ## One entry of embedded code

  defp entry(%{"kind" => "handler"} = entry, holder, artifact, files, namespaces, ctx) do
    case code(entry, files[entry["path"]]) do
      {:ok, code} -> handler(Handler.read(code), entry, holder, artifact, namespaces, ctx)
      :error -> [not_analyzed(entry, holder, ctx)]
    end
  end

  defp entry(entry, holder, _artifact, _files, _namespaces, ctx),
    do: [not_analyzed(entry, holder, ctx)]

  defp handler(h, entry, holder, artifact, namespaces, ctx) do
    event = event(entry["attribute"])
    accompanies? = offers_already?(holder.id, ctx) and not h.cancels

    calls =
      if accompanies?,
        do: [],
        else:
          for(
            name <- h.calls,
            ns <- namespaces,
            item <- offer(holder, artifact, ns, script_address(name, holder, ctx), event),
            do: item
          )

    navigations =
      Enum.flat_map(
        h.navigations,
        &navigation(&1, entry, holder, artifact, namespaces, event, ctx)
      )

    incomplete = if h.complete, do: [], else: [not_analyzed(entry, holder, ctx)]
    calls ++ navigations ++ incomplete
  end

  # `script name in file` for a function that a script of the page
  # declares, else `script name`.
  defp script_address(name, holder, ctx) do
    case ctx.declared[page(holder, ctx)][name] do
      nil -> Ui.script_address(name)
      file -> Ui.script_address(name, file)
    end
  end

  defp event("href"), do: "click"
  defp event("on" <> event) when event != "", do: event
  defp event(_), do: nil

  defp offers_already?(id, ctx) do
    MapSet.member?(ctx.offered, id) or
      Enum.any?(Map.get(ctx.children, id, []), &offers_already?(&1, ctx))
  end

  defp offer(holder, artifact, namespace, address, event) do
    interaction = Ui.interaction(artifact, "web", namespace, address)
    [{:element, interaction}, {:link, Ui.offers(holder, interaction, hints: %{"event" => event})}]
  end

  defp navigation({:local, path}, _entry, holder, artifact, namespaces, event, _ctx) do
    address = Contract.http_address("GET", path)

    for ns <- namespaces,
        item <- [
          {:element, operation(artifact, ns, address, path)},
          {:link, Link.new("requests", holder.id, operation(artifact, ns, address, path).id)}
          | offer(holder, artifact, ns, address, event)
        ],
        do: item
  end

  defp navigation({:external, host, path}, _entry, holder, artifact, _ns, _event, _ctx) do
    op = operation(artifact, host, Contract.http_address("GET", path), path)
    [{:element, op}, {:link, Link.new("requests", holder.id, op.id)}]
  end

  defp navigation(:fragment, _entry, _holder, _artifact, _ns, _event, _ctx), do: []

  defp navigation(to, entry, holder, _artifact, _ns, _event, ctx) do
    detail =
      case to do
        {:relative, path} -> Url.clean(path)
        _ -> entry["attribute"]
      end

    [diagnostic("unresolved_address", entry, holder, ctx, detail)]
  end

  defp operation(artifact, namespace, address, path) do
    namespace = Contract.namespace(namespace)

    Element.new("operation", artifact.source, Contract.key("http", namespace, address),
      name: address,
      parent: artifact.id,
      attributes: %{
        "http" => %{"method" => "GET", "path" => path},
        "contract" => Contract.attribute("call", "http", namespace, address)
      }
    )
  end

  # The code of a handler: in an HTML document the value of the attribute
  # at the entry's offset, otherwise the bytes there, if they are UTF-8.
  defp code(_entry, nil), do: :error

  defp code(entry, {content, tree}) do
    value =
      (tree && attribute_value(tree, entry["offset"])) ||
        slice(content, entry["offset"], entry["length"])

    cond do
      value == nil -> :error
      entry["attribute"] == "href" -> script_url(value)
      true -> {:ok, value}
    end
  end

  defp attribute_value(tree, offset) do
    Enum.find_value(SdmapHtml.Tree.nodes(tree), fn
      %SdmapHtml.Element{attributes: attributes} ->
        Enum.find_value(attributes, &if(&1.value_offset == offset, do: &1.value))

      _ ->
        nil
    end)
  end

  defp slice(content, offset, length)
       when is_integer(offset) and is_integer(length) and offset >= 0 and length >= 0 and
              offset + length <= byte_size(content) do
    value = binary_part(content, offset, length)
    if String.valid?(value), do: value
  end

  defp slice(_content, _offset, _length), do: nil

  # A `javascript:` URL: its code, percent-decoded as a browser does.
  defp script_url(value) do
    case Regex.run(~r/\A[\t\n\f\r ]*javascript:(.*)\z/is, value) do
      [_, code] -> {:ok, percent_decode(code)}
      nil -> :error
    end
  end

  defp percent_decode(code) do
    decoded = URI.decode(code)
    if String.valid?(decoded), do: decoded, else: code
  rescue
    ArgumentError -> code
  end

  ## Diagnostics

  defp not_analyzed(entry, holder, ctx),
    do: diagnostic("script_not_analyzed", entry, holder, ctx, entry["attribute"])

  defp diagnostic(code, entry, holder, ctx, detail) do
    {:diagnostic, state(holder, ctx),
     Ui.diagnostic(code, @analyzer,
       path: entry["path"],
       line: entry["line"],
       column: entry["column"],
       detail: detail
     )}
  end

  # The nearest screen or area at or above an element.
  defp state(nil, _ctx), do: nil
  defp state(%Element{type: type} = e, _ctx) when type in @states, do: e
  defp state(%Element{parent: parent}, ctx), do: state(ctx.by_id[parent], ctx)

  # The screens and areas with diagnostics, as copies that only hold the
  # new diagnostics: `SdmapSdk.Ui.contribute/4` makes enrichments of them.
  defp diagnosed(found, _by_id) do
    for({:diagnostic, %Element{} = state, d} <- found, do: {state, d})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {state, list} ->
      %{state | attributes: %{"diagnostics" => Ui.diagnostics(list)}}
    end)
  end
end
