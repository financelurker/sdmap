# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtmlAnalyzer.Page do
  @moduledoc """
  The user interface of one HTML document: its screen, areas and UI
  elements, the interactions they offer, the requests they send, the code
  embedded in them, and diagnostics, built with `SdmapSdk.Ui` from the
  parsed tree (`SdmapHtml.Document`) and what the dialects recognized in it.

  See `SdmapHtmlAnalyzer.Analyzer` for the rules. `build/1` is a pure
  function of the page; every list it returns may still hold the same
  interaction or operation twice, which `SdmapSdk.Ui.contribute/4` merges.
  """

  alias SdmapHtml.{Element, Text, Tree, Url}
  alias SdmapSdk.{Diagnostic, Link, Ui}
  alias SdmapSdk.Dialect.{Address, Mark}
  alias SdmapSpec.Contract

  @analyzer "html"
  @human_events ~w(onclick ondblclick onchange oninput onkeydown onkeyup onkeypress
                   oncontextmenu onsubmit)
  @word ~r/^[a-z][a-z0-9_]*$/
  @max_label 200
  @js_types ~w(text/javascript application/javascript application/ecmascript text/ecmascript
               application/x-javascript text/jscript text/livescript module)
  @limits ~w(depth_limit_exceeded attribute_limit_exceeded node_limit_exceeded
             character_reference_limit_exceeded too_many_diagnostics input_too_large)a

  @enforce_keys [:artifact, :key, :path, :bytes, :tree]
  defstruct [
    :artifact,
    :holder,
    :key,
    :path,
    :bytes,
    :tree,
    results: [],
    dialects: [],
    namespaces: [nil],
    analyzers: [],
    origins: %{}
  ]

  @typedoc """
  A page to build:

    * `artifact`: the artifact element the document belongs to, the
      parent of the contracts it offers and requests
    * `holder`: the element that holds the document's file, the parent of
      its screen and shared areas: the artifact or a library (by default
      the artifact)
    * `key`: the document's key, such as `templates/owners/edit.html`
    * `path`: its path in its source, such as the full path in the JAR
    * `bytes`: its bytes, for the positions of attribute values
    * `tree`: the parsed document
    * `results`: what the dialects recognized, `{type, result}` in their
      fixed order (`SdmapSdk.Dialect.run/3`)
    * `dialects`: the dialects of the run, for the owners of prefixes
    * `namespaces`: the namespaces of the application, sorted; `[nil]`
      if it has none
    * `analyzers`: the types of the analyzers of the build; the code of a
      language that has an analyzer of its own is left to it, and gets no
      `script_not_analyzed` or `style_not_analyzed` here
    * `origins`: the bytes of the files that elements copied in by a
      dialect's expansion come from (`SdmapHtml.Element` `origin`), by
      path, for the positions of their attribute values
  """
  @type t :: %__MODULE__{
          artifact: SdmapSdk.Element.t(),
          holder: SdmapSdk.Element.t() | nil,
          key: String.t(),
          path: String.t(),
          bytes: binary(),
          tree: SdmapHtml.Document.t(),
          results: [{String.t(), SdmapSdk.Dialect.Result.t()}],
          dialects: [SdmapSdk.Dialect.entry()],
          namespaces: [String.t() | nil],
          analyzers: [String.t()],
          origins: %{String.t() => binary()}
        }

  @typedoc """
  What a page adds to the map, before it is merged: besides elements,
  links, enrichments and warnings, the element that `represents` the
  document's file (its screen, or the first shared area of a fragment
  document; `nil` if it has neither), the ids of the shared areas it
  defines, and the fragments it includes (`t:include/0`), which are
  resolved once every page of the artifact is built.
  """
  @type built :: %{
          elements: [SdmapSdk.Element.t()],
          links: [Link.t()],
          enrichments: [SdmapSdk.Enrichment.t()],
          warnings: [Diagnostic.t()],
          representative: SdmapSdk.Element.t() | nil,
          shared: [SdmapSpec.Id.t()],
          includes: [include()]
        }

  @typedoc """
  A fragment that the screen or area `from` shows: the id of the shared
  area it names (`to`), whether it is shown only under a condition, and
  the diagnostic to record at `from` if the artifact has no such area.
  """
  @type include :: %{
          from: SdmapSdk.Element.t(),
          to: SdmapSpec.Id.t(),
          conditional: boolean(),
          unresolved: map()
        }

  @doc """
  A screen with only diagnostics, for a document that could not be
  parsed (such as one over the size limit), with the code of the problem
  as its detail; a child of `holder`, the element that holds its file.
  """
  @spec unparsed(SdmapSdk.Element.t(), String.t(), String.t(), atom()) :: built()
  def unparsed(holder, key, path, code) do
    diagnostic =
      Ui.diagnostic(diagnostic_code(code), @analyzer,
        path: path,
        line: 1,
        column: 1,
        detail: Atom.to_string(code)
      )

    screen =
      Ui.screen(holder, key, %{kind: "page", location: Ui.location(path, 1, 1)},
        attributes: %{"diagnostics" => [diagnostic]}
      )

    %{
      elements: [screen],
      links: [],
      enrichments: [],
      warnings: [],
      representative: screen,
      shared: [],
      includes: []
    }
  end

  @doc "Builds the page."
  @spec build(t()) :: built()
  def build(%__MODULE__{} = page) do
    nodes = Tree.nodes(page.tree)
    index = Map.new(nodes, &{&1.id, &1})
    parents = parents(page.tree.children, nil, %{})
    dialect = dialect_info(page.results)
    ctx = %{page: page, index: index, parents: parents, dialect: dialect}
    recognized = recognize(nodes, ctx)
    ctx = Map.merge(ctx, %{recognized: recognized, top: top(recognized, ctx)})

    {code_entries, code_diagnostics} = embedded(nodes, ctx)

    diagnostics =
      (parser_diagnostics(page) ++
         code_diagnostics ++
         dialect_diagnostics(ctx) ++ unknown_attributes(nodes, ctx))
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> relocate(ctx)

    structure = structure(ctx, code_entries, diagnostics)
    {interaction_elements, links, request_diagnostics} = requests(ctx, structure)
    {include_links, includes} = includes(ctx, structure)

    # Diagnostics of requests are found after the structure; they are
    # added to their screens and areas here.
    request_diagnostics = relocate(request_diagnostics, ctx)

    structure_elements =
      structure
      |> Map.values()
      |> Enum.map(&add_diagnostics(&1, request_diagnostics, structure))

    information = information(ctx, structure, links)

    %{
      elements: structure_elements ++ interaction_elements,
      links: links ++ include_links ++ information,
      enrichments: Enum.flat_map(page.results, fn {_, r} -> r.enrichments end),
      warnings: Enum.flat_map(page.results, fn {_, r} -> r.warnings end) ++ dialect.mark_warnings,
      representative: structure[ctx.top],
      shared: for({id, {:shared, _}} <- recognized, do: structure[id].id) |> Enum.sort(),
      includes: includes
    }
  end

  # The holder of what belongs to the document as a whole: its screen, or
  # in a fragment document (which has no screen), its first fragment.
  defp top(recognized, %{dialect: %{fragment_document: true}}) do
    recognized
    |> Enum.filter(&match?({_, {:shared, _}}, &1))
    |> Enum.map(&elem(&1, 0))
    |> Enum.min(fn -> :screen end)
  end

  defp top(_recognized, _ctx), do: :screen

  # In a fragment document, what is held by the document as a whole is
  # recorded at its first fragment.
  defp relocate(by_holder, %{top: :screen}), do: by_holder

  defp relocate(by_holder, %{top: top}) do
    case Map.pop(by_holder, :screen) do
      {nil, rest} -> rest
      {list, rest} -> Map.update(rest, top, list, &(&1 ++ list))
    end
  end

  ## Tree

  defp parents(nodes, parent, acc) do
    Enum.reduce(nodes, acc, fn
      %Element{id: id, children: children}, acc -> parents(children, id, Map.put(acc, id, parent))
      node, acc -> Map.put(acc, node.id, parent)
    end)
  end

  # The ancestors of a node, nearest first.
  defp ancestors(id, parents) do
    case parents[id] do
      nil -> []
      parent -> [parent | ancestors(parent, parents)]
    end
  end

  # The nearest recognized element at or above `id` that passes `filter`,
  # or `:screen`.
  defp holder(id, ctx, filter) do
    Enum.find([id | ancestors(id, ctx.parents)], :screen, fn i ->
      case ctx.recognized[i] do
        nil -> false
        {type, _kind} -> filter.(type)
      end
    end)
  end

  defp area_holder(id, ctx), do: holder(id, ctx, &(&1 in [:area, :shared]))
  defp any_holder(id, ctx), do: holder(id, ctx, fn _ -> true end)

  # The file a node is in: the page's, or the one an element was copied
  # in from.
  defp path_of(%Element{origin: origin}, _ctx) when is_binary(origin), do: origin
  defp path_of(_node, ctx), do: ctx.page.path

  # The nearest area above (not at) a node.
  defp container(id, ctx) do
    case ancestors(id, ctx.parents) do
      [] -> :screen
      [parent | _] -> area_holder(parent, ctx)
    end
  end

  ## What the dialects said

  defp dialect_info(results) do
    marks =
      for {_type, r} <- results, m <- r.marks, reduce: %{} do
        acc -> Map.update(acc, m.node, m, &merge_mark(&1, m))
      end

    {marks, mark_warnings} = check_marks(marks)

    bindings =
      for {_type, r} <- results, b <- r.bindings, b.kind == "field", reduce: %{} do
        acc -> Map.put_new(acc, b.node, b.name)
      end

    fragments =
      for {_type, r} <- results, f <- r.fragments, reduce: %{} do
        acc -> Map.put_new(acc, f.node, f.name)
      end

    {diagnostics, unresolved} = reported(results)

    %{
      types: MapSet.new(results, &elem(&1, 0)),
      fragments: fragments,
      fragment_document:
        fragments != %{} and Enum.any?(results, fn {_, r} -> r.fragment_document end),
      includes: for({_type, r} <- results, i <- r.includes, do: i),
      marks: marks,
      mark_warnings: mark_warnings,
      bindings: bindings,
      addresses: group(results, :addresses),
      offers: group(results, :offers),
      presents: for({_type, r} <- results, p <- r.presents, do: p),
      carries: for({_type, r} <- results, c <- r.carries, do: c),
      diagnostics: diagnostics,
      unresolved: unresolved
    }
  end

  # The dialects' diagnostics, and the nodes whose address a dialect could
  # not resolve and none replaces: their markup address is not the one
  # they send. An address that one dialect could not resolve and another
  # one resolves (`:replaces`) is resolved: its diagnostic is left out.
  defp reported(results) do
    replaced =
      for {_type, r} <- results,
          a <- r.addresses,
          a.mode == :replaces,
          into: MapSet.new(),
          do: a.node

    open? = fn d -> d.code == "unresolved_address" and not MapSet.member?(replaced, d.node) end

    diagnostics =
      for {type, r} <- results,
          d <- r.diagnostics,
          d.code != "unresolved_address" or open?.(d),
          do: {type, d}

    unresolved =
      for {_type, r} <- results,
          d <- r.diagnostics,
          d.node != nil and open?.(d),
          into: MapSet.new(),
          do: d.node

    {diagnostics, unresolved}
  end

  defp group(results, field) do
    for {_type, r} <- results, entry <- Map.fetch!(r, field), reduce: %{} do
      acc -> Map.update(acc, entry.node, [entry], &(&1 ++ [entry]))
    end
  end

  # The first dialect by type that says something about a member wins.
  defp merge_mark(first, other) do
    Map.merge(first, other, fn
      :node, v, _ -> v
      _k, nil, v -> v
      _k, v, _ -> v
    end)
  end

  defp check_marks(marks) do
    Enum.map_reduce(Enum.sort(marks), [], fn {node, m}, warnings ->
      if m.kind == nil or Regex.match?(@word, m.kind) do
        {{node, m}, warnings}
      else
        warning =
          Diagnostic.warning(
            :invalid_dialect_mark,
            "A dialect marked a node with a kind that is not a word; it is ignored",
            %{"node" => to_string(node)}
          )

        {{node, %{m | kind: nil}}, [warning | warnings]}
      end
    end)
    |> then(fn {marks, warnings} -> {Map.new(marks), Enum.reverse(warnings)} end)
  end

  ## Recognition

  # Which nodes become areas, shared areas (fragments) and UI elements:
  # `%{id => {:area | :shared | :ui, kind}}`. In a fragment document, only
  # what is in a fragment: Thymeleaf never shows the rest.
  defp recognize(nodes, %{dialect: dialect} = ctx) do
    nodes
    |> natural_and_named(dialect)
    |> Map.merge(
      Map.new(dialect.fragments, fn {id, _name} ->
        {id, {:shared, shared_kind(ctx.index[id])}}
      end)
    )
    |> Map.filter(fn {id, _} -> not outside?(id, ctx) end)
  end

  # Whether a node is outside every fragment of a fragment document.
  defp outside?(id, %{dialect: %{fragment_document: true}} = ctx),
    do: not Enum.any?([id | ancestors(id, ctx.parents)], &is_map_key(ctx.dialect.fragments, &1))

  defp outside?(_id, _ctx), do: false

  defp shared_kind(%Element{} = el) do
    case natural(el) do
      {:area, kind} -> kind
      _ -> "fragment"
    end
  end

  defp shared_kind(_), do: "fragment"

  defp natural_and_named(nodes, dialect) do
    named =
      MapSet.new(
        Map.keys(dialect.addresses) ++
          Map.keys(dialect.offers) ++
          for({node, %Mark{kind: kind}} <- dialect.marks, kind != nil, do: node)
      )

    for %Element{} = el <- nodes, reduce: %{} do
      acc ->
        mark_kind = dialect.marks[el.id] && dialect.marks[el.id].kind

        case {natural(el), MapSet.member?(named, el.id)} do
          {nil, false} -> acc
          {nil, true} -> Map.put(acc, el.id, {:ui, mark_kind || fallback_kind(el)})
          {{type, kind}, _} -> Map.put(acc, el.id, {type, mark_kind || kind})
        end
    end
  end

  @by_name %{
    "form" => {:area, "form"},
    "nav" => {:area, "navigation"},
    "menu" => {:area, "menu"},
    "dialog" => {:area, "dialog"},
    "button" => {:ui, "button"},
    "select" => {:ui, "select"},
    "textarea" => {:ui, "field"}
  }

  defp natural(%Element{namespace: :html, name: name}) when is_map_key(@by_name, name),
    do: Map.fetch!(@by_name, name)

  defp natural(%Element{namespace: :html, name: "input"} = el), do: input_kind(el)

  defp natural(%Element{namespace: :html, name: name} = el) when name in ["a", "area"] do
    cond do
      Tree.attribute?(el, "href") -> {:ui, "link"}
      name == "a" -> role(el)
      true -> nil
    end
  end

  defp natural(%Element{namespace: :html} = el), do: role(el) || handled(el)
  defp natural(_), do: nil

  # An element with a handler of an event that a human causes, such as a
  # `div` with `onclick`; not the document's own elements.
  defp handled(%Element{name: name}) when name in ["html", "head", "body"], do: nil

  defp handled(el) do
    if Enum.any?(el.attributes, &(&1.name in @human_events)), do: {:ui, "element"}
  end

  defp input_kind(el) do
    case type(el) do
      t when t in ["submit", "image", "button", "reset"] -> {:ui, "button"}
      "hidden" -> nil
      "checkbox" -> {:ui, "checkbox"}
      "radio" -> {:ui, "radio"}
      _ -> {:ui, "field"}
    end
  end

  defp role(el) do
    case el |> Tree.attribute("role") |> lower() do
      "navigation" -> {:area, "navigation"}
      r when r in ["menu", "menubar"] -> {:area, "menu"}
      "toolbar" -> {:area, "toolbar"}
      "dialog" -> {:area, "dialog"}
      _ -> nil
    end
  end

  defp fallback_kind(%Element{name: name}) when name in ["a", "area"], do: "link"
  defp fallback_kind(_), do: "element"

  defp type(el), do: el |> Tree.attribute("type") |> lower()

  defp lower(nil), do: nil
  defp lower(s), do: s |> String.trim() |> String.downcase()

  ## Structure

  # The screen (`:screen`) and the element of each recognized node, by id.
  defp structure(ctx, code_entries, diagnostics) do
    page = ctx.page

    screen =
      Ui.screen(
        page.holder || page.artifact,
        page.key,
        %{kind: "page", label: title(page.tree), location: Ui.location(page.path, 1, 1)},
        attributes:
          compact(%{
            "embedded_code" => Map.get(code_entries, :screen, []),
            "diagnostics" => Map.get(diagnostics, :screen, [])
          })
      )

    # Shared areas are named by their fragment, not among siblings.
    children =
      ctx.recognized
      |> Enum.reject(&match?({_, {:shared, _}}, &1))
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()
      |> Enum.group_by(&container(&1, ctx))

    names =
      for {parent, ids} <- children,
          {id, {local, order}} <-
            Enum.zip(ids, Ui.siblings(Enum.map(ids, &sibling(&1, ctx)))),
          into: %{},
          do: {id, {parent, local, order}}

    initial = if ctx.top == :screen, do: %{screen: screen}, else: %{}

    ctx.recognized
    |> Map.keys()
    |> Enum.sort()
    |> Enum.reduce(initial, fn id, built ->
      case ctx.recognized[id] do
        {:shared, _kind} ->
          Map.put(built, id, shared(id, ctx, code_entries, diagnostics))

        _ ->
          {parent, local, order} = names[id]

          Map.put(
            built,
            id,
            element(id, built[parent], local, order, ctx, code_entries, diagnostics)
          )
      end
    end)
  end

  defp shared(id, ctx, code_entries, diagnostics) do
    {:shared, kind} = ctx.recognized[id]
    el = ctx.index[id]
    mark = ctx.dialect.marks[id] || %Mark{node: id}

    ui = %{
      kind: kind,
      label: label(el, ctx),
      label_key: mark.label_key,
      location: Ui.location(path_of(el, ctx), el.line, el.column),
      conditional: mark.conditional,
      repeated: mark.repeated
    }

    attributes =
      compact(%{
        "embedded_code" => Map.get(code_entries, id, []),
        "diagnostics" => Map.get(diagnostics, id, [])
      })

    name = ctx.dialect.fragments[id]

    Ui.shared_area(ctx.page.holder || ctx.page.artifact, ctx.page.key, name, ui,
      name: ui.label || name,
      attributes: attributes
    )
  end

  defp sibling(id, ctx) do
    {_type, kind} = ctx.recognized[id]
    el = ctx.index[id]

    name =
      Enum.find(
        [
          Tree.attribute(el, "id"),
          Tree.attribute(el, "name"),
          ctx.dialect.bindings[id],
          label_key(id, ctx),
          label(el, ctx)
        ],
        &(is_binary(&1) and String.trim(&1) != "")
      )

    {kind, name && String.trim(name)}
  end

  # A message key is more stable than the text it stands for.
  defp label_key(id, ctx) do
    case ctx.dialect.marks[id] do
      %Mark{label_key: key} -> key
      nil -> nil
    end
  end

  defp element(id, parent, local, order, ctx, code_entries, diagnostics) do
    {type, kind} = ctx.recognized[id]
    el = ctx.index[id]
    mark = ctx.dialect.marks[id] || %Mark{node: id}
    label = label(el, ctx)

    ui = %{
      kind: kind,
      label: label,
      label_key: mark.label_key,
      source_order: order,
      location: Ui.location(path_of(el, ctx), el.line, el.column),
      conditional: mark.conditional,
      repeated: mark.repeated
    }

    attributes =
      compact(%{
        "embedded_code" => Map.get(code_entries, id, []),
        "diagnostics" => if(type == :area, do: Map.get(diagnostics, id, []), else: [])
      })

    opts = [name: label || local, attributes: attributes]

    case type do
      :area -> Ui.area(parent, local, ui, opts)
      :ui -> Ui.ui_element(parent, local, ui, opts)
    end
  end

  defp add_diagnostics(element, by_holder, structure) do
    holder = Enum.find_value(structure, fn {h, e} -> if e.id == element.id, do: h end)

    case Map.get(by_holder, holder, []) do
      [] ->
        element

      more ->
        all = Ui.diagnostics(Map.get(element.attributes, "diagnostics", []) ++ more)
        %{element | attributes: Map.put(element.attributes, "diagnostics", all)}
    end
  end

  ## Labels

  defp title(tree) do
    case Tree.elements(tree, "title") do
      [t | _] -> normalize(Tree.text(t))
      [] -> nil
    end
  end

  defp label(el, ctx) do
    mark = ctx.dialect.marks[el.id]

    (mark && mark.label) || aria_label(el) || own_label(el, mark, ctx)
  end

  defp aria_label(el), do: el |> Tree.attribute("aria-label") |> normalize()

  # A text that a dialect builds at run time is no label.
  defp own_label(_el, %Mark{dynamic_text: true}, _ctx), do: nil
  defp own_label(el, _mark, ctx), do: own_label(el, ctx)

  defp own_label(%Element{name: "input"} = el, ctx) do
    case type(el) do
      "image" -> el |> Tree.attribute("alt") |> normalize()
      t when t in ["submit", "button", "reset"] -> el |> Tree.attribute("value") |> normalize()
      _ -> field_label(el, ctx)
    end
  end

  defp own_label(%Element{name: name} = el, ctx) when name in ["select", "textarea"],
    do: field_label(el, ctx)

  defp own_label(%Element{name: name} = el, ctx) when name in ["a", "button"],
    do: el.children |> Enum.map_join(&shown(&1, ctx)) |> normalize()

  defp own_label(_el, _ctx), do: nil

  # The text a node shows: an element in a link or button that a dialect
  # gives a label (such as the text of a message key) shows that label.
  defp shown(%Text{text: text}, _ctx), do: text

  defp shown(%Element{} = el, ctx) do
    case ctx.dialect.marks[el.id] do
      %Mark{label: label} when is_binary(label) -> label
      _ -> Enum.map_join(el.children, &shown(&1, ctx))
    end
  end

  defp shown(_node, _ctx), do: ""

  # `<label for="id">`, or else a `<label>` around the field; the field's
  # own text, such as the options of a `select`, is not part of it.
  defp field_label(el, ctx) do
    id = Tree.attribute(el, "id")

    by_for =
      id &&
        Enum.find_value(Tree.elements(ctx.page.tree, "label"), fn l ->
          if Tree.attribute(l, "for") == id, do: normalize(text_without(l, el.id))
        end)

    by_for ||
      Enum.find_value(ancestors(el.id, ctx.parents), fn a ->
        case ctx.index[a] do
          %Element{name: "label"} = l -> normalize(text_without(l, el.id))
          _ -> nil
        end
      end)
  end

  # The text of a node without that of the element `id` inside it.
  defp text_without(%Element{id: id}, id), do: ""

  defp text_without(%Element{children: children}, id),
    do: Enum.map_join(children, &text_without(&1, id))

  defp text_without(%Text{text: text}, _id), do: text
  defp text_without(_node, _id), do: ""

  # A text with U+FFFD, which stands for bytes that could not be decoded
  # (the page's diagnostics tell), is no label: rather none than a garbled
  # one.
  defp normalize(nil), do: nil

  defp normalize(text) do
    case text |> String.split() |> Enum.join(" ") do
      "" -> nil
      t -> if String.contains?(t, "\uFFFD"), do: nil, else: String.slice(t, 0, @max_label)
    end
  end

  ## Fragments

  # The `includes` links of fragments that the page defines in place (a
  # page shows the fragments it defines where they are), and the
  # fragments its nodes include, to be resolved by the analyzer.
  defp includes(ctx, structure) do
    in_place =
      for {id, {:shared, _}} <- ctx.recognized,
          from = structure[container(id, ctx)],
          from != nil,
          do: Ui.includes(from, structure[id])

    named =
      for include <- ctx.dialect.includes,
          Map.has_key?(ctx.index, include.node),
          not outside?(include.node, ctx),
          from = structure[include_holder(include, ctx)],
          from != nil do
        el = ctx.index[include.node]
        key = Ui.child_key(include.document, include.fragment)

        %{
          from: from,
          to: SdmapSdk.Element.new("area", ctx.page.artifact.source, key).id,
          conditional: include.conditional == true,
          unresolved:
            Ui.diagnostic("unresolved_fragment", @analyzer,
              path: path_of(el, ctx),
              line: el.line,
              column: el.column,
              detail: include.document <> " :: " <> include.fragment
            )
        }
      end

    {in_place, named}
  end

  # A replaced node is not shown itself, so the fragment is shown by what
  # holds the node; an inserted one is shown inside the node.
  defp include_holder(%{mode: :insert, node: node}, ctx), do: area_holder(node, ctx)
  defp include_holder(%{node: node}, ctx), do: container(node, ctx)

  ## Information

  # The `presents` links of the elements that the dialects name (or of
  # the nearest screen, area or UI element holding the node), and the
  # `carries` links of the interactions that a node or the elements
  # inside it offer (of a form: those that send it), joined by their ends.
  defp information(ctx, structure, links) do
    presents =
      for p <- ctx.dialect.presents,
          Map.has_key?(ctx.index, p.node),
          not outside?(p.node, ctx),
          from = structure[any_holder(p.node, ctx)],
          from != nil,
          do:
            Ui.presents(from, p.target,
              shows: p.shows,
              edits: p.edits,
              errors: p.errors,
              object_errors: p.object_errors,
              heuristic: p.heuristic
            )

    offered =
      links
      |> Enum.filter(&(&1.type == "offers"))
      |> Enum.group_by(& &1.from, & &1.to)

    carries =
      for c <- ctx.dialect.carries,
          Map.has_key?(ctx.index, c.node),
          not outside?(c.node, ctx),
          id <- carrier_ids(ctx.index[c.node], ctx),
          element = structure[id],
          element != nil,
          interaction <- Map.get(offered, element.id, []),
          uniq: true,
          do:
            Ui.carries(interaction, c.target,
              input: c.input,
              output: c.output,
              name: c.name,
              heuristic: c.heuristic
            )

    Ui.join_information(presents ++ carries)
  end

  defp descendant_ids(el), do: el |> descendants() |> Enum.map(& &1.id)

  # The nodes whose interactions carry what a node's `carries` says: a
  # form and the submit elements that send it (a link or another button
  # in a form sends none of its fields); any other node and the elements
  # inside it.
  defp carrier_ids(%Element{namespace: :html, name: "form"} = form, ctx),
    do: [form.id | Enum.map(submits(form, ctx), & &1.id)]

  defp carrier_ids(el, _ctx), do: [el.id | descendant_ids(el)]

  ## Requests and offers

  # The interactions and operations that the page's elements offer and
  # request, the links, and diagnostics of what cannot be resolved.
  defp requests(ctx, structure) do
    found =
      for id <- ctx.recognized |> Map.keys() |> Enum.sort(),
          from = structure[id],
          entry <- requests_of(id, ctx) ++ offers_of(id, ctx),
          do: {id, from, entry}

    {elements, links} =
      for {_id, from, entry} <- found, reduce: {[], []} do
        {es, ls} ->
          {new_es, new_ls} = targets(entry, from, ctx.page)
          {new_es ++ es, new_ls ++ ls}
      end

    diagnostics =
      for {id, _from, {:unresolved, el, detail}} <- found do
        {area_holder(id, ctx),
         Ui.diagnostic("unresolved_address", @analyzer,
           path: path_of(el, ctx),
           line: el.line,
           column: el.column,
           detail: detail
         )}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    {elements, links, diagnostics}
  end

  # What a node requests: from its markup, unless a dialect replaces it,
  # and what the dialects add.
  defp requests_of(id, ctx) do
    el = ctx.index[id]
    addresses = Map.get(ctx.dialect.addresses, id, [])
    {replacing, adding} = Enum.split_with(addresses, &(&1.mode == :replaces))

    own =
      cond do
        replacing == [] and MapSet.member?(ctx.dialect.unresolved, id) -> []
        replacing == [] -> markup_requests(el, ctx)
        # A form sends through its submit buttons, which take its address.
        el.name == "form" and submits(el, ctx) != [] -> []
        true -> Enum.map(replacing, &{:address, &1})
      end

    own ++ Enum.map(adding, &{:address, &1})
  end

  defp markup_requests(%Element{name: name} = el, _ctx) when name in ["a", "area"] do
    if Tree.attribute?(el, "href"),
      do: [markup("GET", Tree.attribute(el, "href"), el, el)],
      else: []
  end

  defp markup_requests(%Element{name: "form"} = form, ctx) do
    if submits(form, ctx) == [], do: form_request(form, form, nil, ctx), else: []
  end

  defp markup_requests(el, ctx) do
    with true <- submit?(el),
         %Element{} = form <- form_of(el, ctx) do
      form_request(form, el, el, ctx)
    else
      _ -> []
    end
  end

  # The request a form sends through `control` (a submit button, or the
  # form itself): `formmethod` and `formaction` of the button win.
  defp form_request(form, el, control, ctx) do
    method = method(form, control)
    action = control && Tree.attribute(control, "formaction")

    cond do
      method == nil ->
        []

      action != nil ->
        [markup(method, action, el, el)]

      MapSet.member?(ctx.dialect.unresolved, form.id) ->
        []

      replaced = replaced(form, ctx) ->
        Enum.map(replaced, &{:address, &1})

      true ->
        [markup(method, Tree.attribute(form, "action"), el, form)]
    end
  end

  defp replaced(form, ctx) do
    case ctx.dialect.addresses |> Map.get(form.id, []) |> Enum.filter(&(&1.mode == :replaces)) do
      [] -> nil
      list -> list
    end
  end

  # The HTTP method of a form, or `nil` for `method="dialog"` (no request).
  defp method(form, control) do
    written = (control && Tree.attribute(control, "formmethod")) || Tree.attribute(form, "method")

    case lower(written) do
      "post" -> override(form) || "POST"
      "dialog" -> nil
      _ -> "GET"
    end
  end

  # A hidden `_method` input (PUT, PATCH or DELETE over POST).
  defp override(form) do
    form
    |> descendants()
    |> Enum.find_value(&method_override/1)
  end

  defp method_override(%Element{name: "input"} = i) do
    with "hidden" <- type(i),
         "_method" <- Tree.attribute(i, "name"),
         m when m in ["put", "patch", "delete"] <- i |> Tree.attribute("value") |> lower() do
      String.upcase(m)
    else
      _ -> nil
    end
  end

  defp method_override(_), do: nil

  defp descendants(%Element{children: children}),
    do: Enum.flat_map(children, &[&1 | descendants(&1)])

  defp descendants(_), do: []

  defp submit?(%Element{namespace: :html, name: "button"} = el),
    do: type(el) in [nil, "", "submit"]

  defp submit?(%Element{namespace: :html, name: "input"} = el),
    do: type(el) in ["submit", "image"]

  defp submit?(_), do: false

  defp submits(form, ctx) do
    for %Element{} = el <- descendants(form),
        submit?(el),
        form_of(el, ctx) == form,
        do: el
  end

  defp form_of(el, ctx) do
    Enum.find_value(ancestors(el.id, ctx.parents), fn a ->
      case ctx.index[a] do
        %Element{name: "form", namespace: :html} = f -> f
        _ -> nil
      end
    end)
  end

  defp markup(method, url, el, written) do
    case Url.classify(url) do
      {:local, path} -> {:http, method, path, nil}
      {:external, host, path} -> {:http, method, path, host}
      {:relative, path} -> {:unresolved, written, Url.clean(path)}
      :empty -> {:unresolved, el, nil}
      _ -> :none
    end
  end

  defp offers_of(id, ctx),
    do: ctx.dialect.offers |> Map.get(id, []) |> Enum.map(&{:offer, &1})

  # The elements and links of one request or offer of `from`.
  defp targets({:http, method, path, nil}, from, page) do
    address = Contract.http_address(method, path)

    for ns <- page.namespaces, reduce: {[], []} do
      {es, ls} ->
        op = operation(page.artifact, "http", ns, address, method, path)
        interaction = Ui.interaction(page.artifact, "web", ns, address)

        {[op, interaction | es],
         [Link.new("requests", from.id, op.id), Ui.offers(from, interaction) | ls]}
    end
  end

  defp targets({:http, method, path, host}, from, page) do
    op = operation(page.artifact, "http", host, Contract.http_address(method, path), method, path)
    {[op], [Link.new("requests", from.id, op.id)]}
  end

  defp targets({:address, %Address{} = a}, from, page) do
    attributes = if a.heuristic, do: %{"heuristic" => true}, else: %{}
    namespaces = if a.namespace == nil, do: page.namespaces, else: [a.namespace]
    {method, path} = split_address(a)

    for ns <- namespaces, reduce: {[], []} do
      {es, ls} ->
        op = operation(page.artifact, a.technology, ns, a.address, method, path)
        request = Link.new("requests", from.id, op.id, attributes)

        if a.offer and a.technology == "http" and ns in page.namespaces do
          interaction = Ui.interaction(page.artifact, "web", ns, a.address)
          offer = Ui.offers(from, interaction, hints: a.hints, heuristic: a.heuristic)
          {[op, interaction | es], [request, offer | ls]}
        else
          {[op | es], [request | ls]}
        end
    end
  end

  defp targets({:offer, offer}, from, page) do
    interaction =
      Ui.interaction(page.artifact, offer.technology, offer.namespace, offer.address,
        name: offer.name
      )

    {[interaction],
     [Ui.offers(from, interaction, hints: offer.hints, heuristic: offer.heuristic)]}
  end

  defp targets(_other, _from, _page), do: {[], []}

  defp split_address(%Address{technology: "http", address: address}) do
    case String.split(address, " ", parts: 2) do
      [method, path] -> {method, path}
      _ -> {nil, nil}
    end
  end

  defp split_address(_), do: {nil, nil}

  defp operation(artifact, technology, namespace, address, method, path) do
    namespace = Contract.namespace(namespace)

    http =
      if technology == "http" and method != nil,
        do: %{"http" => %{"method" => method, "path" => path}},
        else: %{}

    SdmapSdk.Element.new(
      "operation",
      artifact.source,
      Contract.key(technology, namespace, address),
      name: address,
      parent: artifact.id,
      attributes:
        Map.put(http, "contract", Contract.attribute("call", technology, namespace, address))
    )
  end

  ## Embedded code

  # The entries of `embedded_code` by holder, and the diagnostics they
  # cause as `{holder, diagnostic}`.
  defp embedded(nodes, ctx) do
    found =
      for %Element{namespace: :html} = el <- nodes,
          not outside?(el.id, ctx),
          entry <- code_of(el, Map.put(ctx, :path, path_of(el, ctx))),
          do: {el, entry}

    entries =
      found
      |> Enum.group_by(fn {el, _} -> any_holder(el.id, ctx) end, &elem(&1, 1))
      |> Map.new(fn {holder, list} -> {holder, Ui.embedded_code(list)} end)

    diagnostics =
      for {el, entry} <- found,
          d <- code_diagnostics(entry, ctx.page.analyzers),
          do: {area_holder(el.id, ctx), d}

    {entries, diagnostics}
  end

  defp code_of(%Element{name: "script"} = el, ctx) do
    cond do
      not js?(el) -> []
      src = attribute(el, "src") -> reference("js", "external_script", src, ctx)
      true -> text_code("js", "script", el, ctx)
    end
    |> Kernel.++(handlers(el, ctx))
  end

  defp code_of(%Element{name: "style"} = el, ctx),
    do: text_code("css", "style", el, ctx) ++ handlers(el, ctx)

  defp code_of(%Element{name: "link"} = el, ctx) do
    rel = el |> Tree.attribute("rel") |> lower() |> to_string() |> String.split()
    href = attribute(el, "href")

    if ("stylesheet" in rel and href) && String.trim(href.value) != "",
      do: reference("css", "external_style", href, ctx) ++ handlers(el, ctx),
      else: handlers(el, ctx)
  end

  defp code_of(%Element{name: name} = el, ctx) when name in ["a", "area"] do
    href = attribute(el, "href")

    script =
      if href && Url.classify(href.value) == :script,
        do: [attribute_code("js", "handler", href, ctx)],
        else: []

    script ++ handlers(el, ctx)
  end

  defp code_of(el, ctx), do: handlers(el, ctx)

  defp js?(el), do: lower(Tree.attribute(el, "type")) in [nil, "" | @js_types]

  defp handlers(el, ctx) do
    for a <- el.attributes,
        a.value_offset != nil and a.value_length > 0 do
      cond do
        String.starts_with?(a.name, "on") and byte_size(a.name) > 2 ->
          attribute_code("js", "handler", a, ctx)

        a.name == "style" ->
          attribute_code("css", "style_attribute", a, ctx)

        true ->
          nil
      end
    end
    |> Enum.reject(&is_nil/1)
  end

  defp attribute(el, name), do: Enum.find(el.attributes, &(&1.name == name))

  defp attribute_code(language, kind, a, ctx) do
    {line, column} = value_position(a, ctx.path, ctx.page)

    compact(%{
      "language" => language,
      "kind" => kind,
      "attribute" => if(kind in ["handler", "style_attribute"], do: a.name),
      "path" => ctx.path,
      "offset" => a.value_offset,
      "length" => a.value_length,
      "line" => line,
      "column" => column
    })
  end

  defp reference(_language, _kind, %{value_offset: nil}, _ctx), do: []

  defp reference(language, kind, a, ctx) do
    [Map.put(attribute_code(language, kind, a, ctx), "src", Url.clean(a.value))]
  end

  defp text_code(language, kind, el, ctx) do
    for %Text{} = t <- el.children, String.trim(t.text) != "" do
      %{
        "language" => language,
        "kind" => kind,
        "path" => ctx.path,
        "offset" => t.offset,
        "length" => t.length,
        "line" => t.line,
        "column" => t.column
      }
    end
  end

  # `script_not_analyzed` or `style_not_analyzed`, unless the build has
  # an analyzer of the code's language, which reports what it cannot
  # analyze itself; and `external_resource` for a reference outside the
  # artifact.
  defp code_diagnostics(entry, analyzers) do
    code = if entry["language"] == "css", do: "style_not_analyzed", else: "script_not_analyzed"
    at = [path: entry["path"], line: entry["line"], column: entry["column"]]

    analyzed =
      if entry["language"] in analyzers,
        do: [],
        else: [Ui.diagnostic(code, @analyzer, at ++ [detail: entry["attribute"]])]

    if entry["src"] && Url.external?(entry["src"]),
      do: analyzed ++ [Ui.diagnostic("external_resource", @analyzer, at)],
      else: analyzed
  end

  # Line and column of an attribute's value, counted from the attribute's
  # name in the original bytes (of the file it comes from; if that cannot
  # be read, the attribute's own position).
  defp value_position(a, path, page) do
    case if(path == page.path, do: page.bytes, else: page.origins[path]) do
      nil ->
        {a.line, a.column}

      bytes ->
        segment = binary_part(bytes, a.offset, a.value_offset - a.offset)
        advance(chars(segment, page.tree.encoding), a.line, a.column)
    end
  end

  defp chars(bytes, "utf-16" <> _ = encoding) do
    endian = if encoding == "utf-16be", do: :big, else: :little

    case :unicode.characters_to_binary(bytes, {:utf16, endian}) do
      utf8 when is_binary(utf8) -> String.codepoints(utf8)
      _ -> List.duplicate("x", div(byte_size(bytes), 2))
    end
  end

  defp chars(bytes, "utf-8"), do: String.codepoints(bytes)
  defp chars(bytes, _single_byte), do: for(<<b <- bytes>>, do: <<b>>)

  defp advance(["\r", "\n" | rest], line, _col), do: advance(rest, line + 1, 1)
  defp advance(["\r\n" | rest], line, _col), do: advance(rest, line + 1, 1)
  defp advance([c | rest], line, _col) when c in ["\r", "\n"], do: advance(rest, line + 1, 1)
  defp advance([_ | rest], line, col), do: advance(rest, line, col + 1)
  defp advance([], line, col), do: {line, col}

  ## Diagnostics

  defp parser_diagnostics(page) do
    for d <- page.tree.diagnostics do
      {:screen,
       Ui.diagnostic(diagnostic_code(d.code), @analyzer,
         path: page.path,
         line: d.line,
         column: d.column,
         detail: Atom.to_string(d.code)
       )}
    end
  end

  defp diagnostic_code(code) when code in @limits, do: "limit_exceeded"
  defp diagnostic_code(_code), do: "malformed_markup"

  defp dialect_diagnostics(ctx) do
    for {type, d} <- ctx.dialect.diagnostics,
        Regex.match?(@word, d.code) do
      holder =
        if is_map_key(ctx.index, d.node), do: area_holder(d.node, ctx), else: :screen

      {holder,
       Ui.diagnostic(d.code, type,
         path: path_of(ctx.index[d.node], ctx),
         line: d.line,
         column: d.column,
         detail: d.detail
       )}
    end
  end

  # Attributes with a prefix of a dialect that recognized nothing in this
  # document, because it did not apply or failed: once per name and area.
  defp unknown_attributes(_nodes, %{page: %{dialects: []}}), do: []

  defp unknown_attributes(nodes, ctx) do
    {ordered, _} = SdmapSdk.Dialect.order(ctx.page.dialects)

    prefixes =
      for {m, _} <- ordered,
          p <- m.prefixes(),
          is_binary(p) and Regex.match?(~r/^[a-z][a-z0-9_.:-]*[:-]$/, p),
          do: {p, m.type()}

    for %Element{} = el <- nodes,
        a <- el.attributes,
        owner = owner(prefixes, a.name),
        owner != nil,
        not MapSet.member?(ctx.dialect.types, owner) do
      {area_holder(el.id, ctx), a, path_of(el, ctx)}
    end
    |> Enum.uniq_by(fn {holder, a, _} -> {holder, a.name} end)
    |> Enum.map(fn {holder, a, path} ->
      {holder,
       Ui.diagnostic("unknown_dialect_attribute", @analyzer,
         path: path,
         line: a.line,
         column: a.column,
         detail: a.name
       )}
    end)
  end

  defp owner(prefixes, name) do
    Enum.find_value(prefixes, fn {p, t} -> if String.starts_with?(name, p), do: t end)
  end

  defp compact(map), do: map |> Enum.reject(fn {_, v} -> v in [nil, []] end) |> Map.new()
end
