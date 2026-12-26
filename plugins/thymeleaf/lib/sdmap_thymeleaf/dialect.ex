# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleaf.Dialect do
  @moduledoc ~S"""
  Dialect `thymeleaf` of the `html` analyzer (`SdmapSdk.Dialect`): reads
  what the attributes of Thymeleaf's standard dialect say about the user
  interface of a template. Attributes are written `th:x` or `data-th-x`.
  Expressions are only read (`SdmapThymeleaf.Expressions`), never
  evaluated; SpEL in `${…}` is not interpreted.

  | Attribute | Result |
  |---|---|
  | `th:href` (links), `th:action` (forms), `th:formaction` (buttons) | the address of a link expression `@{…}`, which replaces the one of the markup; a link with only `th:href` is a link all the same. What cannot be resolved without evaluating is reported as `unresolved_address`, with the expression as written, except one preprocessed from parameters of the fragment around it (`@{__${link}__}`), whose callers give the address |
  | `th:method`, `th:formmethod` | the HTTP method of a form's address; `put`, `patch` and `delete` as a hidden `_method` input would make them |
  | `th:object`, `th:field` | bindings `object` and `field` by name (`*{lastName}`, `${owner}`); types are not known here |
  | `th:fragment` | a fragment, which the `html` analyzer records as a shared area |
  | `th:replace`, `th:insert`, `th:include`, `th:substituteby` | an include of a fragment `~{template :: name}`; the template's key is that of the map's template with this view name (such as one below `spring.thymeleaf.prefix`, which `spring` reads), or else `prefix`, the name and `suffix`. What is not a fragment name (a markup selector, a whole template, an expression) is reported as `unresolved_fragment`, except a bare `${p}` where `p` is a parameter of the fragment around it: the place where a layout shows the caller's content |
  | `th:if`, `th:unless`, `th:case` | the node and every node in it, up to the fragment it is in, are `conditional`; so are includes there |
  | `th:each` | likewise `repeated` |
  | `th:text`, `th:utext` (and `th:value` of buttons) with a message expression `#{key}` | `label_key`, and as `label` the key's text in the default message bundle, if it has the key (otherwise the markup's text stays the label). A `<label for>` gives them to its field |
  | text of a link or button with inline expressions (`[[…]]`, `[(…)]`), unless `th:inline="none"` | `dynamic_text`, and as `label` the text without them, if any is left |
  | `th:attr="href=@{…}, title=…"` | each assignment as the attribute `th:href` and so on; one written as its own attribute wins |
  | `th:on…` | `script_not_analyzed`: the handler is built at run time |
  | other attributes of the standard dialect | nothing: they do not change what can be operated |
  | anything else | `unknown_dialect_attribute`, once per name and document |

  Before that, a fragment that `th:replace` or `th:insert` calls with
  constant arguments (text literals, message expressions) is put in place
  of the call, with the arguments in place of its parameters
  (`expand/2`, `SdmapThymeleaf.Expand`); its elements are read as the
  caller's, located in the fragment's file.

  A document is a **fragment document**, which is no screen of its own,
  if it defines a fragment and every element of its `<body>` is in a
  fragment or holds one, such as a layout or a file of fragments.

  ## Options

    * `prefix`, `suffix`: how a template name becomes a document key, as
      Spring Boot's defaults (`templates/` and `.html`)
    * `messages`: base names of the message bundle below the classpath
      root; the first one the artifact has is read (default
      `["messages"]`, as Spring Boot)

  The dialect applies to every run; a document without Thymeleaf
  attributes gives an empty result. Documents below `prefix` with
  `suffix` are templates, which Thymeleaf's parser reads with `/>`
  closing every element (`self_closing?/2`), and so are the map's
  templates that have a view name.
  """

  @behaviour SdmapSdk.Dialect

  alias SdmapHtml.{Element, Tree}
  alias SdmapSdk.Dialect.{Address, Binding, Fragment, Include, Mark, Result, UiDiagnostic}
  alias SdmapSpec.Contract
  alias SdmapThymeleaf.{Expand, Expressions, Messages}

  @defaults %{"prefix" => "templates/", "suffix" => ".html", "messages" => ["messages"]}
  @max_detail 200

  # Attributes of the standard dialect that are read here.
  @read ~w(href action formaction method formmethod object field fragment replace insert
           include substituteby if unless case each text utext value)

  # Attributes of the standard dialect that do not change what can be
  # operated, where or how: texts, styles, other attributes' values.
  @harmless ~w(abbr accept accept-charset accesskey align alt alt-title archive assert attr
               attrappend attrprepend async audio autocomplete autofocus autoplay axis
               background bgcolor block border cellpadding cellspacing challenge charset
               checked cite class classappend classid codebase codetype cols colspan compact
               content contenteditable contextmenu controls data datetime declare default
               defer dir disabled draggable dropzone enctype errorclass errors for form
               formenctype formnovalidate formtarget frame frameborder headers height hidden
               high hreflang hspace http-equiv icon id inline ismap keytype kind label lang
               lang-xmllang list longdesc loop low manifest marginheight marginwidth max
               maxlength media min multiple name nowrap novalidate open optimum pattern
               placeholder poster preload pubdate radiogroup readonly rel remove required rev
               reversed rows rowspan rules sandbox scheme scope scoped scrolling seamless
               selected size sizes span spellcheck src srclang standby start step style
               styleappend summary switch tabindex target title type usemap valign valuetype
               vspace width with wrap xmlbase xmllang xmlspace)

  @impl true
  def type, do: "thymeleaf"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def language, do: "html"

  @impl true
  def prefixes, do: ["data-th-", "th:"]

  # `named`: the keys of the templates with a view name; `keys`: see
  # `template_keys/2`, by source.
  @impl true
  def prepare(context) do
    templates =
      for e <- context.elements,
          e.type == "template",
          view = e.attributes["view_name"],
          do: {e.source, view, e.key}

    keys =
      for {source, view, key} <- templates, is_binary(view), reduce: %{} do
        acc ->
          Map.update(acc, source, %{view => key}, fn views ->
            Map.update(views, view, key, &min(&1, key))
          end)
      end

    %{named: MapSet.new(templates, &elem(&1, 2)), keys: keys}
  end

  @impl true
  def self_closing?(key, context) do
    options = Map.merge(@defaults, context.options || %{})

    (String.starts_with?(key, options["prefix"]) and String.ends_with?(key, options["suffix"])) or
      MapSet.member?(context.prepared.named, key)
  end

  @doc """
  The key of each template of `source` that the map names by its view
  name, such as `fragments/layout` for `views/fragments/layout.html`
  where the templates are kept in `views/`; the smallest key if two
  have one name.
  """
  @spec template_keys(SdmapSdk.Dialect.Context.t(), String.t()) :: %{String.t() => String.t()}
  def template_keys(context, source), do: Map.get(context.prepared.keys, source, %{})

  @doc "The document key of a template name: a template of the map by its view name, or `prefix`, the name and `suffix`."
  @spec document_key(String.t(), %{String.t() => String.t()}, map()) :: String.t()
  def document_key(template, keys, options) do
    name = String.trim_leading(template, "/")
    Map.get(keys, name) || options["prefix"] <> name <> options["suffix"]
  end

  @doc """
  Puts fragments called with constant arguments in place of the call
  (`SdmapThymeleaf.Expand`).
  """
  @impl true
  def expand(document, context),
    do:
      Expand.expand(document, %{context | options: Map.merge(@defaults, context.options || %{})})

  @impl true
  def validate_options(options) do
    errors =
      for {key, value} <- Enum.sort(options),
          error <- option_error(key, value),
          do: error

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp option_error(key, value) when key in ["prefix", "suffix"] do
    if is_binary(value) and not String.contains?(value, ["..", "\\"]),
      do: [],
      else: [{"/" <> key, "must be a path text without `..` or `\\`, such as templates/"}]
  end

  defp option_error("messages", value) when is_list(value) and value != [] do
    for {name, i} <- Enum.with_index(value),
        not (is_binary(name) and name != "" and
               not String.contains?(name, ["..", "\\"]) and
               not String.starts_with?(name, "/")),
        do:
          {"/messages/#{i}",
           "must be a relative base name without `..`, such as messages/messages"}
  end

  defp option_error("messages", _value),
    do: [{"/messages", "must be a non-empty list of base names, such as [\"messages\"]"}]

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the thymeleaf dialect"}]

  @impl true
  def analyze(document, context) do
    options = Map.merge(@defaults, context.options || %{})
    elements = for %Element{} = e <- Tree.nodes(document.tree), do: e

    ctx = %{
      document: document,
      options: options,
      elements: elements,
      by_id: Map.new(elements, &{&1.id, &1}),
      parents: parents(document.tree.children, nil, %{}),
      attributes: Map.new(elements, &{&1.id, own(&1)}),
      keys: template_keys(context, document.source)
    }

    fragments = fragments(ctx)
    ctx = Map.put(ctx, :fragments, Map.new(fragments, &{&1.node, &1}))
    ctx = Map.put(ctx, :params, params(ctx))
    {addresses, address_diagnostics} = addresses(ctx)
    {includes, include_diagnostics} = includes(ctx)

    {:ok,
     %Result{
       addresses: addresses,
       bindings: bindings(ctx),
       marks: marks(ctx, Messages.load(document, options["messages"])),
       fragments: Enum.map(fragments, &%Fragment{node: &1.node, name: &1.name}),
       includes: includes,
       fragment_document: fragment_document?(ctx),
       diagnostics: address_diagnostics ++ include_diagnostics ++ attribute_diagnostics(ctx)
     }}
  end

  ## Tree

  defp parents(nodes, parent, acc) do
    Enum.reduce(nodes, acc, fn
      %Element{id: id, children: children}, acc -> parents(children, id, Map.put(acc, id, parent))
      node, acc -> Map.put(acc, node.id, parent)
    end)
  end

  defp ancestors(id, parents) do
    case parents[id] do
      nil -> []
      parent -> [parent | ancestors(parent, parents)]
    end
  end

  # The Thymeleaf attributes of an element: `%{name => attribute}`, the
  # name without its prefix, in lower case; `th:x` wins over `data-th-x`.
  # The assignments of `th:attr` count as such attributes, unless the
  # element has them itself.
  defp own(%Element{attributes: attributes}) do
    own =
      for a <- Enum.reverse(attributes),
          name = local(String.downcase(a.name)),
          name != nil,
          into: %{},
          do: {name, a}

    assigned =
      for {name, value} <- Expressions.assignments(own["attr"] && own["attr"].value),
          into: %{},
          do: {name, %{own["attr"] | value: value}}

    Map.merge(assigned, own)
  end

  defp local("th:" <> name) when name != "", do: name
  defp local("data-th-" <> name) when name != "", do: name
  defp local(_), do: nil

  defp value(ctx, id, name) do
    case ctx.attributes[id][name] do
      nil -> nil
      a -> a.value
    end
  end

  defp has?(ctx, id, name), do: Map.has_key?(ctx.attributes[id], name)

  # The node and its ancestors up to the fragment it is in (included):
  # what a condition there applies to wherever the fragment is shown.
  defp scope(id, ctx) do
    {inside, rest} =
      Enum.split_while([id | ancestors(id, ctx.parents)], &(not is_map_key(ctx.fragments, &1)))

    inside ++ Enum.take(rest, 1)
  end

  defp conditional?(id, ctx),
    do: Enum.any?(scope(id, ctx), fn i -> Enum.any?(~w(if unless case), &has?(ctx, i, &1)) end)

  defp repeated?(id, ctx), do: Enum.any?(scope(id, ctx), &has?(ctx, &1, "each"))

  ## Fragments

  defp fragments(ctx) do
    for el <- ctx.elements,
        has?(ctx, el.id, "fragment"),
        {:ok, name, params} <- [Expressions.signature(value(ctx, el.id, "fragment"))],
        do: %{node: el.id, name: name, params: params}
  end

  # The parameters of the fragments around each node.
  defp params(ctx) do
    Map.new(ctx.elements, fn el ->
      {el.id,
       for(
         i <- [el.id | ancestors(el.id, ctx.parents)],
         f = ctx.fragments[i],
         f != nil,
         p <- f.params,
         into: MapSet.new(),
         do: p
       )}
    end)
  end

  defp fragment_document?(%{fragments: fragments}) when fragments == %{}, do: false

  defp fragment_document?(ctx) do
    holders =
      for id <- Map.keys(ctx.fragments),
          a <- ancestors(id, ctx.parents),
          into: MapSet.new(),
          do: a

    case Enum.find(ctx.elements, &(&1.name == "body" and &1.namespace == :html)) do
      nil ->
        false

      body ->
        body
        |> descendants()
        |> Enum.all?(fn el ->
          MapSet.member?(holders, el.id) or
            Enum.any?([el.id | ancestors(el.id, ctx.parents)], &is_map_key(ctx.fragments, &1))
        end)
    end
  end

  defp descendants(%Element{children: children}),
    do: for(%Element{} = c <- children, d <- [c | descendants(c)], do: d)

  @include_modes %{
    "replace" => :replace,
    "substituteby" => :replace,
    "insert" => :insert,
    "include" => :insert
  }

  defp includes(ctx) do
    found =
      for el <- ctx.elements,
          {name, mode} <- Enum.sort(@include_modes),
          a = ctx.attributes[el.id][name],
          a != nil,
          do: include(el, a, mode, ctx)

    {for({:ok, i} <- found, do: i), for({:error, d} <- found, do: d)}
  end

  defp include(el, a, mode, ctx) do
    case Expressions.fragment(a.value) do
      {:fragment, template, name} ->
        {:ok,
         %Include{
           node: el.id,
           document: document_key(template, ctx),
           fragment: name,
           mode: mode,
           conditional: conditional?(el.id, ctx)
         }}

      {:parameter, param} ->
        if MapSet.member?(ctx.params[el.id], param),
          do: :slot,
          else: {:error, diagnostic("unresolved_fragment", el, a)}

      :error ->
        {:error, diagnostic("unresolved_fragment", el, a)}
    end
  end

  defp document_key(nil, ctx), do: ctx.document.key
  defp document_key(template, ctx), do: document_key(template, ctx.keys, ctx.options)

  ## Addresses

  defp addresses(ctx) do
    found =
      for el <- ctx.elements,
          el.namespace == :html,
          {name, method} <- requests(el, ctx),
          a = ctx.attributes[el.id][name],
          not placeholder?(a.value, ctx.params[el.id]),
          do: address(el, a, method)

    {for({:ok, a} <- found, do: a), for({:error, d} <- found, do: d)}
  end

  # A value preprocessed from parameters of the fragment around it, such
  # as `@{__${link}__}`: the copies at the callers give the address.
  defp placeholder?(value, params) do
    case Regex.scan(~r/__\$\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}__/, value) do
      [] -> false
      found -> Enum.all?(found, fn [_, p] -> MapSet.member?(params, p) end)
    end
  end

  # The attributes of an element that hold a link expression for a
  # request, with the request's method (`nil`: none).
  defp requests(%Element{name: name} = el, ctx) when name in ["a", "area"] do
    if has?(ctx, el.id, "href"), do: [{"href", "GET"}], else: []
  end

  defp requests(%Element{name: "form"} = el, ctx) do
    if has?(ctx, el.id, "action"), do: [{"action", form_method(el, ctx)}], else: []
  end

  defp requests(%Element{name: name} = el, ctx) when name in ["button", "input"] do
    if has?(ctx, el.id, "formaction") do
      form = Enum.find_value(ancestors(el.id, ctx.parents), &form(ctx.by_id[&1]))
      written = method_of(el, ctx, "formmethod")

      method =
        cond do
          written != nil -> method_name(written, form, ctx)
          form != nil -> form_method(form, ctx)
          true -> "GET"
        end

      [{"formaction", method}]
    else
      []
    end
  end

  defp requests(_el, _ctx), do: []

  defp form(%Element{name: "form", namespace: :html} = f), do: f
  defp form(_), do: nil

  defp form_method(form, ctx), do: method_name(method_of(form, ctx, "method"), form, ctx)

  # The method as written in `th:x` (a literal) or in `x`.
  defp method_of(el, ctx, name) do
    case value(ctx, el.id, name) do
      nil -> el |> Tree.attribute(name) |> then(&(&1 && String.downcase(String.trim(&1))))
      written -> Expressions.literal(written) || :dynamic
    end
  end

  defp method_name(written, form, ctx) do
    case written do
      "post" -> override(form, ctx) || "POST"
      m when m in ["put", "patch", "delete"] -> String.upcase(m)
      "dialog" -> nil
      :dynamic -> :dynamic
      _ -> "GET"
    end
  end

  # A hidden `_method` input of a POST form.
  defp override(nil, _ctx), do: nil

  defp override(form, ctx) do
    Enum.find_value(descendants(form), fn
      %Element{name: "input"} = i ->
        with "hidden" <- i |> Tree.attribute("type") |> downcase(),
             "_method" <- Tree.attribute(i, "name"),
             m when m in ["put", "patch", "delete"] <-
               Expressions.literal(value(ctx, i.id, "value") || Tree.attribute(i, "value")) do
          String.upcase(m)
        else
          _ -> nil
        end

      _ ->
        nil
    end)
  end

  defp downcase(nil), do: nil
  defp downcase(s), do: s |> String.trim() |> String.downcase()

  defp address(_el, _a, nil), do: :none

  defp address(el, a, :dynamic), do: {:error, diagnostic("unresolved_address", el, a)}

  defp address(el, a, method) do
    case Expressions.link(a.value) do
      {:ok, {:local, path, heuristic}} ->
        {:ok,
         %Address{
           node: el.id,
           technology: "http",
           address: Contract.http_address(method, path),
           mode: :replaces,
           heuristic: heuristic
         }}

      {:ok, {:external, host, path}} ->
        {:ok,
         %Address{
           node: el.id,
           technology: "http",
           namespace: host,
           address: Contract.http_address(method, path),
           mode: :replaces
         }}

      :error ->
        {:error, diagnostic("unresolved_address", el, a)}
    end
  end

  ## Bindings

  defp bindings(ctx) do
    for el <- ctx.elements,
        {name, kind} <- [{"object", "object"}, {"field", "field"}],
        a = ctx.attributes[el.id][name],
        a != nil,
        {:ok, bound} <- [Expressions.binding(a.value)],
        do: %Binding{node: el.id, kind: kind, name: bound, expression: detail(a.value)}
  end

  ## Marks

  @inlined ~r/\[\[.*?\]\]|\[\(.*?\)\]/s

  defp marks(ctx, bundle) do
    by_node =
      for el <- ctx.elements,
          mark <- mark(el, ctx, bundle),
          reduce: %{} do
        acc -> Map.update(acc, mark.node, mark, &merge(&1, mark))
      end

    Map.values(by_node)
  end

  defp mark(el, ctx, bundle) do
    own =
      %Mark{
        node: el.id,
        kind: kind(el, ctx),
        conditional: if(conditional?(el.id, ctx), do: true),
        repeated: if(repeated?(el.id, ctx), do: true)
      }
      |> put_label(message(el, ctx), bundle)
      |> put_inlined(el, ctx)

    label_for =
      with "label" <- el.name,
           target when is_binary(target) <- label_target(el, ctx),
           key when key != nil <- message(el, ctx),
           %Element{} = field <- Enum.find(ctx.elements, &(field_id(&1, ctx) == target)) do
        [put_label(%Mark{node: field.id}, key, bundle)]
      else
        _ -> []
      end

    if own == %Mark{node: el.id}, do: label_for, else: [own | label_for]
  end

  # The field a `<label>` is for: `for`, or a text literal in `th:for`.
  defp label_target(el, ctx),
    do: Tree.attribute(el, "for") || Expressions.text(value(ctx, el.id, "for") || "")

  # A field's id: `id`, or the name `th:field` binds, which Thymeleaf
  # writes as the id.
  defp field_id(el, ctx) do
    case Expressions.binding(value(ctx, el.id, "field")) do
      {:ok, name} -> Tree.attribute(el, "id") || name
      :error -> Tree.attribute(el, "id")
    end
  end

  defp put_label(mark, nil, _bundle), do: mark

  defp put_label(mark, key, bundle),
    do: %{mark | label_key: key, label: Messages.label(bundle, key)}

  # Text with inline expressions (`[[…]]`, `[(…)]`) of a link or button
  # without a message key: its text is built at run time, so only the
  # constant rest, if any, is its label.
  defp put_inlined(%Mark{label_key: nil} = mark, %Element{name: name} = el, ctx)
       when name in ["a", "button"] do
    text = Tree.text(el)

    if Regex.match?(@inlined, text) and inlining?(el.id, ctx) do
      rest = @inlined |> Regex.replace(text, " ") |> String.split() |> Enum.join(" ")
      %{mark | dynamic_text: true, label: if(rest != "", do: rest)}
    else
      mark
    end
  end

  defp put_inlined(mark, _el, _ctx), do: mark

  # Inlining applies unless the nearest `th:inline` says `none`.
  defp inlining?(id, ctx) do
    nearest = Enum.find([id | ancestors(id, ctx.parents)], &has?(ctx, &1, "inline"))
    nearest == nil or String.downcase(String.trim(value(ctx, nearest, "inline"))) != "none"
  end

  # A link that only `th:href` makes one.
  defp kind(%Element{name: name} = el, ctx) when name in ["a", "area"] do
    if has?(ctx, el.id, "href") and not Tree.attribute?(el, "href"), do: "link"
  end

  defp kind(_el, _ctx), do: nil

  # The message key of an element's text, or of a button's value.
  defp message(el, ctx) do
    written =
      value(ctx, el.id, "text") || value(ctx, el.id, "utext") ||
        if el.name == "input", do: value(ctx, el.id, "value")

    case Expressions.message_key(written) do
      {:ok, key} -> key
      :error -> nil
    end
  end

  # Own members win over those of another source (a `<label for>`).
  defp merge(first, other) do
    Map.merge(first, other, fn
      :node, v, _ -> v
      _k, nil, v -> v
      _k, v, _ -> v
    end)
  end

  ## Diagnostics of attributes

  defp attribute_diagnostics(ctx) do
    found =
      for el <- ctx.elements,
          {name, a} <- Enum.sort_by(ctx.attributes[el.id], fn {_, a} -> a.offset end),
          name not in @read and name not in @harmless,
          do: {name, el, a}

    handlers =
      for {"on" <> _, el, a} <- found, do: diagnostic("script_not_analyzed", el, a, a.name)

    unknown =
      found
      |> Enum.reject(&match?({"on" <> _, _, _}, &1))
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.map(fn {_, el, a} -> diagnostic("unknown_dialect_attribute", el, a, a.name) end)

    handlers ++ unknown
  end

  defp diagnostic(code, el, a, detail \\ nil) do
    %UiDiagnostic{
      node: el.id,
      code: code,
      detail: detail || detail(a.value),
      line: a.line,
      column: a.column
    }
  end

  defp detail(nil), do: nil

  defp detail(value) do
    case value |> String.split() |> Enum.join(" ") do
      "" -> nil
      text -> String.slice(text, 0, @max_detail)
    end
  end
end
