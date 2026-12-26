# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleafSpring.Dialect do
  @moduledoc ~S"""
  Dialect `thymeleaf_spring` of the `html` analyzer (`SdmapSdk.Dialect`):
  Thymeleaf with Spring MVC. It claims no attribute prefix: it reads the
  `th:` attributes that the `thymeleaf` dialect owns, and, read-only,
  what the `spring` analyzer found in the controllers
  (`SdmapThymeleafSpring.Facts`). It applies only if `thymeleaf-spring` is
  in the artifact.

  **The page of a template.** A template's view name is its key without
  `spring.thymeleaf.prefix` and `.suffix` (`SdmapThymeleafSpring.Config`).
  The handler methods whose `spring.views` return that name, or that
  `renders` the template, show it; the paths of the `http` operations
  they expose are the URLs of the page. All of it is inferred, so every
  result below is `heuristic`.

  | Template | Result |
  |---|---|
  | `<form>` without `action` or `th:action` | It sends to its page: an address that replaces the markup's, with the form's method, for each URL of the page |
  | relative `th:href`, `th:action` (`@{{id}/edit(id=…)}`), relative `href`, `action` | Resolved against each URL of the page as a browser does; the address replaces the one that could not be resolved |
  | `th:object="${owner}"` | The model attribute `owner` of the page's handlers (`spring.model`, without flash attributes) and the class of its type. The interactions of the form carry the class (`carries`, `input`: the fields of its `th:field`s, `name`: `owner`) |
  | `th:field="*{lastName}"` | The field `presents` it (`edits`) |
  | `th:text`, `th:utext`, `th:value` with `${owner.lastName}` or `*{lastName}` | The element (or the screen or area around it) `presents` the field (`shows`); `th:each="pet : ${owner.pets}"` makes `${pet.name}` the path `pets.name` |
  | `th:errors="*{lastName}"`, `#fields.hasErrors('lastName')`, `#fields.errors('lastName')`, `th:errorclass` | It `presents` the field's validation errors (`errors`) |
  | `th:errors="*{*}"`, `*{all}`, `#fields.errors('*')`, `#fields.allErrors()`; `th:errors="*{global}"`, `#fields.errors('global')`, `#fields.globalErrors()` | It `presents` the validation errors of the form's object as a whole (`object_errors`: `all`, or `global` for those of no field); a check such as `#fields.hasAnyErrors()` only decides whether it is shown |
  | `th:text`, `th:utext`, a button's `th:value` with `#{key}`; `<label for>` (or `th:for` of a text literal, for the field whose `th:field` binds that name) | The text of the key in `spring.messages.basename`'s bundle as the label |

  A field path is recorded only if every part is a field of the class
  (declared or inherited) and a step through a collection has a known
  item type; nothing is guessed. Expressions are parsed with `SdmapSpel`,
  never evaluated.

  ## Options

  None: what the dialect needs it reads from the map and from the
  artifact's `application.properties` or `application.yml` (default
  profile).
  """

  @behaviour SdmapSdk.Dialect

  alias SdmapHtml.{Element, Tree}
  alias SdmapSdk.Dialect.{Address, Carries, Mark, Presents, Result}
  alias SdmapSpec.Contract
  alias SdmapThymeleafSpring.{Config, Expressions, Facts}

  @shown ~w(text utext value)

  @impl true
  def type, do: "thymeleaf_spring"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def language, do: "html"

  @doc "None: an integration reads the attributes of the `thymeleaf` dialect and owns none."
  @impl true
  def prefixes, do: []

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the thymeleaf_spring dialect"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @doc """
  Applies if the map has the library `thymeleaf-spring` (Maven group
  `org.thymeleaf`, an artifact starting with `thymeleaf-spring`, such as
  `thymeleaf-spring6`).
  """
  @impl true
  def applies?(context) do
    Enum.any?(context.elements, fn
      %{type: "library", attributes: %{"group" => "org.thymeleaf", "artifact" => a}}
      when is_binary(a) ->
        String.starts_with?(a, "thymeleaf-spring")

      _ ->
        false
    end)
  end

  # The elements stay in the context, so that they are not kept twice.
  @impl true
  def prepare(context), do: %{Facts.new(context) | by_id: %{}}

  @impl true
  def analyze(document, context) do
    facts = %{context.prepared | by_id: context.by_id}
    config = Config.load(document)
    view = Config.view_name(config, document.key)
    handlers = Facts.handlers(facts, document.source, document.key, view)
    elements = for %Element{} = e <- Tree.nodes(document.tree), do: e

    ctx = %{
      document: document,
      facts: facts,
      handlers: handlers,
      pages: Facts.paths(facts, handlers),
      model: Facts.model(facts, handlers),
      elements: elements,
      by_id: Map.new(elements, &{&1.id, &1}),
      parents: parents(document.tree.children, nil, %{}),
      attributes: Map.new(elements, &{&1.id, own(&1)})
    }

    ctx = Map.merge(ctx, %{objects: %{}, variables: %{}})
    ctx = %{ctx | variables: variables(ctx)}
    ctx = %{ctx | objects: objects(ctx)}
    {presents, carries} = information(ctx)

    {:ok,
     %Result{
       addresses: addresses(ctx),
       presents: presents,
       carries: carries,
       marks: labels(ctx, Config.messages(config, document))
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

  defp descendants(%Element{children: children}),
    do: Enum.flat_map(children, &[&1 | descendants(&1)])

  defp descendants(_), do: []

  # The Thymeleaf attributes of an element by name without prefix, in
  # lower case; `th:x` wins over `data-th-x`.
  defp own(%Element{attributes: attributes}) do
    for a <- Enum.reverse(attributes),
        name = local(String.downcase(a.name)),
        name != nil,
        into: %{},
        do: {name, a.value}
  end

  defp local("th:" <> name) when name != "", do: name
  defp local("data-th-" <> name) when name != "", do: name
  defp local(_), do: nil

  defp th(ctx, id, name), do: ctx.attributes[id][name]

  ## Addresses

  # The requests that depend on the page's URL, resolved against each URL
  # of the page.
  defp addresses(%{pages: []}), do: []

  defp addresses(ctx) do
    for el <- ctx.elements,
        el.namespace == :html,
        {method, target} <- requests(el, ctx),
        {namespace, page} <- ctx.pages,
        path = if(target == :page, do: page, else: Expressions.resolve(page, target)),
        uniq: true do
      %Address{
        node: el.id,
        technology: "http",
        namespace: namespace,
        address: Contract.http_address(method, path),
        mode: :replaces,
        heuristic: true
      }
    end
  end

  # What an element requests relative to its page: `{method, :page}` for
  # the page itself, `{method, segments}` for a relative target.
  defp requests(%Element{name: name} = el, ctx) when name in ["a", "area"] do
    case target(el, ctx, "href") do
      {:ok, segments} -> [{"GET", segments}]
      _ -> []
    end
  end

  defp requests(%Element{name: "form"} = el, ctx) do
    case form_method(el, ctx) do
      nil ->
        []

      method ->
        cond do
          th(ctx, el.id, "action") == nil and not Tree.attribute?(el, "action") ->
            [{method, :page}]

          match?({:ok, _}, target(el, ctx, "action")) ->
            {:ok, segments} = target(el, ctx, "action")
            [{method, segments}]

          true ->
            []
        end
    end
  end

  defp requests(_el, _ctx), do: []

  # A relative target of `th:x`, or else of the markup's `x`.
  defp target(el, ctx, name) do
    case th(ctx, el.id, name) do
      nil -> Expressions.relative_url(Tree.attribute(el, name))
      written -> Expressions.relative_link(written)
    end
  end

  # The method of a form, as the markup or a literal `th:method` writes
  # it; `nil` for `dialog` or one that needs evaluating.
  defp form_method(form, ctx) do
    case th(ctx, form.id, "method") do
      nil -> method_name(Tree.attribute(form, "method"), form, ctx)
      value -> if word = literal(value), do: method_name(word, form, ctx)
    end
  end

  defp method_name(written, form, ctx) do
    case downcase(written) do
      "post" -> override(form, ctx) || "POST"
      m when m in ["put", "patch", "delete"] -> String.upcase(m)
      "dialog" -> nil
      _ -> "GET"
    end
  end

  # A literal written as `'post'` or `post`; `nil` if it needs evaluating.
  defp literal(value) do
    case Regex.run(~r/\A\s*'?([A-Za-z]+)'?\s*\z/, value) do
      [_, word] -> word
      nil -> nil
    end
  end

  # A hidden `_method` input of a POST form.
  defp override(form, ctx) do
    Enum.find_value(descendants(form), fn
      %Element{name: "input"} = i ->
        value = th(ctx, i.id, "value")
        value = if value, do: literal(value), else: Tree.attribute(i, "value")

        with "hidden" <- i |> Tree.attribute("type") |> downcase(),
             "_method" <- Tree.attribute(i, "name"),
             m when m in ["put", "patch", "delete"] <- downcase(value) do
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

  ## Model objects and variables

  # The nodes with `th:object` whose object is known: node id =>
  # `%{class, prefix, name, heuristic}`, the class of the model attribute
  # and the path from it to the object.
  defp objects(ctx) do
    for el <- ctx.elements,
        value = th(ctx, el.id, "object"),
        value != nil,
        [{:variable, [root | rest]}] <- [Expressions.paths(value)],
        %{class: %SdmapSdk.Element{} = class, heuristic: heuristic} <- [ctx.model[root]],
        {:ok, %SdmapSdk.Element{}} <- [Facts.follow(ctx.facts, class, rest)],
        into: %{} do
      {el.id,
       %{class: class, prefix: rest, name: Enum.join([root | rest], "."), heuristic: heuristic}}
    end
  end

  # The iteration variables of `th:each`: node id => `{name, base}`, where
  # the base is the class and path the variable's items are reached by.
  # In document order, so that a variable may iterate over an outer one.
  defp variables(ctx) do
    Enum.reduce(ctx.elements, %{}, fn el, variables ->
      case Expressions.each(th(ctx, el.id, "each")) do
        {:ok, var, expr} ->
          # A variable whose items are not known still hides a model
          # attribute of its name.
          base = iterated(Expressions.paths(expr), el.id, %{ctx | variables: variables})
          Map.put(variables, el.id, {var, base})

        :error ->
          variables
      end
    end)
  end

  defp iterated([path], id, ctx), do: items(path, id, ctx)
  defp iterated(_paths, _id, _ctx), do: nil

  # The items of an iterated path: `%{class, prefix, item}` where `class`
  # and `prefix` are the base for field paths and `item` is the class of
  # each item.
  defp items({:variable, [root]}, _id, ctx) do
    case Facts.items(ctx.facts, ctx.handlers, root) do
      nil -> nil
      item -> %{class: item, prefix: [], item: item}
    end
  end

  defp items(path, id, ctx) do
    with %{class: class, prefix: prefix} <- base(path, id, ctx),
         %SdmapSdk.Element{} = item <- Facts.item_class(ctx.facts, class, prefix) do
      %{class: class, prefix: prefix, item: item}
    else
      _ -> nil
    end
  end

  # The class and full field path that a property path of an expression
  # at node `id` names: `${a.b}` from a `th:each` variable `a` around the
  # node or the model attribute `a`; `*{b}` from the nearest `th:object`.
  defp base({:selection, parts}, id, ctx) do
    case Enum.find_value([id | ancestors(id, ctx.parents)], &ctx.objects[&1]) do
      nil -> nil
      object -> %{class: object.class, prefix: object.prefix ++ parts}
    end
  end

  defp base({:variable, [root | rest]}, id, ctx) do
    # The variable of a `th:each` holds on its own node, too.
    variable =
      Enum.find_value([id | ancestors(id, ctx.parents)], fn a ->
        case ctx.variables[a] do
          {^root, base} -> {:variable, base}
          _ -> nil
        end
      end)

    case {variable, ctx.model[root]} do
      {{:variable, nil}, _} -> nil
      {{:variable, base}, _} -> %{class: base.class, prefix: base.prefix ++ rest}
      {nil, %{class: %SdmapSdk.Element{} = class}} -> %{class: class, prefix: rest}
      _ -> nil
    end
  end

  # A field path that exists: `{class, joined path}`, or `nil`.
  defp field(path, id, ctx) do
    with %{class: class, prefix: [_ | _] = prefix} <- base(path, id, ctx),
         {:ok, _} <- Facts.follow(ctx.facts, class, prefix) do
      {class, Enum.join(prefix, ".")}
    else
      _ -> nil
    end
  end

  ## Information

  defp information(ctx) do
    edits =
      for el <- ctx.elements,
          [path] <- [Expressions.paths(th(ctx, el.id, "field"))],
          {class, field} <- [field(path, el.id, ctx)],
          do: {el.id, class, field}

    shows =
      for el <- ctx.elements,
          name <- @shown,
          not (name == "value" and th(ctx, el.id, "field") != nil),
          path <- Expressions.paths(th(ctx, el.id, name)),
          {class, field} <- [field(path, el.id, ctx)],
          do: {el.id, class, field}

    errors =
      for el <- ctx.elements,
          {name, value} <- Enum.sort(ctx.attributes[el.id]),
          path <- error_paths(name, value, el.id, ctx),
          {class, field} <- [field(path, el.id, ctx)],
          do: {el.id, class, field}

    # The errors of the form's object as a whole, of a `th:object` that
    # is a model attribute itself (not a path into one).
    object_errors =
      for el <- ctx.elements,
          {name, value} <- Enum.sort(ctx.attributes[el.id]),
          kind = Expressions.object_errors(name, value),
          kind != nil,
          %{class: class, prefix: []} <- [base({:selection, []}, el.id, ctx)],
          do: %Presents{node: el.id, target: class.id, object_errors: kind, heuristic: true}

    presents =
      Enum.map(edits, &presents(&1, :edits)) ++
        Enum.map(shows, &presents(&1, :shows)) ++
        Enum.map(errors, &presents(&1, :errors)) ++ object_errors

    {presents, carries(ctx, edits)}
  end

  defp presents({node, class, field}, key),
    do: struct(Presents, [node: node, target: class.id, heuristic: true] ++ [{key, [field]}])

  # The fields whose errors an attribute shows: `th:errors` names one,
  # `th:errorclass` the field of its own `th:field`, and any attribute may
  # ask `#fields.hasErrors('x')` of the form's object.
  defp error_paths("errors", value, _id, _ctx), do: Expressions.paths(value) |> Enum.take(1)

  defp error_paths("errorclass", _value, id, ctx),
    do: ctx |> th(id, "field") |> Expressions.paths() |> Enum.take(1)

  defp error_paths(_name, value, _id, _ctx) do
    for f <- Expressions.error_fields(value), do: {:selection, String.split(f, ".")}
  end

  # The interactions of a form with a known `th:object` carry its class,
  # with the fields of its `th:field`s as input.
  defp carries(ctx, edits) do
    for {id, object} <- ctx.objects,
        %Element{name: "form"} <- [ctx.by_id[id]] do
      inside = MapSet.new(descendants(ctx.by_id[id]), & &1.id)

      %Carries{
        node: id,
        target: object.class.id,
        input:
          for(
            {node, class, field} <- edits,
            class.id == object.class.id and MapSet.member?(inside, node),
            uniq: true,
            do: field
          )
          |> Enum.sort(),
        name: object.name,
        heuristic: true
      }
    end
  end

  ## Labels

  # The texts of message keys from the bundle that Spring reads; a
  # `<label for>` gives its text to its field unless the field has one.
  defp labels(_ctx, bundle) when map_size(bundle) == 0, do: []

  defp labels(ctx, bundle) do
    own =
      for el <- ctx.elements,
          {:ok, key} <- [message(el, ctx)],
          text = bundle[key],
          text != nil,
          into: %{},
          do: {el.id, %Mark{node: el.id, label_key: key, label: text}}

    by_id = Map.new(ctx.elements, &{field_id(&1, ctx), &1})

    given =
      for %Element{name: "label"} = el <- ctx.elements,
          %Mark{} = mark <- [own[el.id]],
          for = label_target(el, ctx),
          %Element{} = field <- [by_id[for]],
          not Map.has_key?(own, field.id),
          into: %{},
          do: {field.id, %{mark | node: field.id}}

    own |> Map.merge(given) |> Map.values()
  end

  # The field a `<label>` is for: `for`, or a text literal in `th:for`.
  defp label_target(el, ctx) do
    case Regex.run(~r/\A\s*'([^']*)'\s*\z/, th(ctx, el.id, "for") || "") do
      [_, target] -> Tree.attribute(el, "for") || target
      nil -> Tree.attribute(el, "for")
    end
  end

  # A field's id: `id`, or the field `th:field` binds, which Thymeleaf
  # writes as the id.
  defp field_id(el, ctx) do
    case Expressions.paths(th(ctx, el.id, "field")) do
      [{_kind, path}] -> Tree.attribute(el, "id") || Enum.join(path, ".")
      _ -> Tree.attribute(el, "id")
    end
  end

  defp message(el, ctx) do
    value =
      th(ctx, el.id, "text") || th(ctx, el.id, "utext") ||
        if(button?(el), do: th(ctx, el.id, "value"))

    Expressions.message_key(value)
  end

  defp button?(%Element{name: "button"}), do: true

  defp button?(%Element{name: "input"} = el),
    do: downcase(Tree.attribute(el, "type")) in ["submit", "button", "reset"]

  defp button?(_), do: false
end
