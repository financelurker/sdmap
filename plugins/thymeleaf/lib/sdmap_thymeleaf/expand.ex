# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleaf.Expand do
  @moduledoc ~S"""
  Puts fragments that are called with constant arguments in place of the
  call, as Thymeleaf does before a template is shown
  (`SdmapThymeleaf.Dialect.expand/2`).

  An element with `th:replace` or `th:insert` that calls a fragment by
  name with only text literals and message expressions as arguments
  (`SdmapThymeleaf.Expressions.call/1`) gets a copy of the fragment's
  element: in place of the element (`th:replace`) or as its only child
  (`th:insert`). The fragment is looked up in the file of the call
  (`::name`) or in the template it names, read through the document's
  `read` function. In the copy, Thymeleaf attributes that are a whole
  `${p}` of a parameter become the argument as written, and `__${p}__`
  becomes the text of a text literal; nothing is evaluated. Where
  `th:switch` then is a text literal, only the children whose `th:case`
  is that literal, or else `*`, are kept, as Thymeleaf shows them, and no
  longer depend on a condition. The copy
  carries no `th:fragment`, and every element of it copied from another
  file names that file as its `origin`. Calls in the copy are expanded
  in turn.

  Calls with other arguments, of a fragment that is not found, and calls
  beyond 8 levels or 10,000 copied nodes per document stay as
  they are; the last two get the diagnostic `limit_exceeded`.
  """

  alias SdmapHtml.{Element, Tree}
  alias SdmapSdk.Dialect.{Document, UiDiagnostic}
  alias SdmapThymeleaf.{Dialect, Expressions, Messages}

  @max_depth 8
  @max_nodes 10_000
  @calls [{"replace", :replace}, {"insert", :insert}]

  @doc "The document's tree with its calls expanded, and diagnostics of calls left at a limit."
  @spec expand(Document.t(), SdmapSdk.Dialect.Context.t()) ::
          {:ok, SdmapHtml.Document.t(), [UiDiagnostic.t()]}
  def expand(%Document{tree: tree} = document, context) do
    state = %{
      document: document,
      context: context,
      options: context.options,
      keys: Dialect.template_keys(context, document.source),
      root: Messages.root(document),
      files: %{document.key => {:ok, nil, tree}},
      budget: @max_nodes,
      limited: []
    }

    {children, state} = nodes(tree.children, {nil, tree}, 0, state)
    expanded = Tree.renumber(%{tree | children: children})
    {:ok, expanded, diagnostics(expanded, state.limited)}
  end

  # `file`: the path the nodes come from (`nil`: the document) and its tree.
  defp nodes(nodes, file, depth, state) do
    {nested, state} = Enum.map_reduce(nodes, state, &node(&1, file, depth, &2))
    {Enum.concat(nested), state}
  end

  defp node(%Element{} = el, file, depth, state) do
    with {mode, a} <- call_attribute(el),
         {:ok, template, name, args} <- Expressions.call(a.value),
         {:ok, path, definition, state} <- definition(template, name, file, state),
         {:ok, values} <- values(definition, args) do
      copy(el, mode, a, {path, definition, values}, depth, state)
    else
      _ -> descend(el, file, depth, state)
    end
  end

  defp node(other, _file, _depth, state), do: {[other], state}

  defp descend(el, file, depth, state) do
    {children, state} = nodes(el.children, file, depth, state)
    {[%{el | children: children}], state}
  end

  defp copy(el, mode, a, {path, {definition, tree}, values}, depth, state) do
    size = count(definition)

    cond do
      depth >= @max_depth -> {[el], limit(state, el, a, "fragment_depth_limit_exceeded")}
      size > state.budget -> {[el], limit(state, el, a, "fragment_node_limit_exceeded")}
      true -> place(el, mode, a, bind(definition, values, path), {path, tree}, depth, state, size)
    end
  end

  defp place(el, mode, a, copy, file, depth, state, size) do
    {[copy], state} = descend(copy, file, depth + 1, %{state | budget: state.budget - size})

    case mode do
      :replace -> {[copy], state}
      :insert -> {[%{el | attributes: List.delete(el.attributes, a), children: [copy]}], state}
    end
  end

  defp limit(state, el, a, detail),
    do: %{state | limited: [{{el.origin, el.offset}, a, detail} | state.limited]}

  # The include attribute of an element: `th:x` wins over `data-th-x`.
  defp call_attribute(el) do
    Enum.find_value(@calls, fn {name, mode} ->
      if a = attribute(el, name), do: {mode, a}
    end)
  end

  ## Definitions

  defp definition(template, name, {path, tree}, state) do
    with {:ok, path, tree, state} <- file(template, path, tree, state),
         %Element{} = el <- Enum.find(Tree.nodes(tree), &defines?(&1, name)) do
      {:ok, path, {el, tree}, state}
    else
      _ -> :error
    end
  end

  defp file(nil, path, tree, state), do: {:ok, path, tree, state}

  defp file(template, _path, _tree, state) do
    key = Dialect.document_key(template, state.keys, state.options)

    case Map.get_lazy(state.files, key, fn -> read(key, state) end) do
      {:ok, path, tree} = found -> {:ok, path, tree, put_in(state.files[key], found)}
      :error -> :error
    end
  end

  defp read(key, %{document: %Document{read: read}, root: root, context: context})
       when is_function(read, 1) do
    closing = if Dialect.self_closing?(key, context), do: :all, else: :void

    with {:ok, bytes} when is_binary(bytes) <- read.(root <> key),
         {:ok, tree} <- SdmapHtml.parse(bytes, self_closing: closing) do
      {:ok, root <> key, tree}
    else
      _ -> :error
    end
  end

  defp read(_key, _state), do: :error

  defp defines?(%Element{} = el, name) do
    case fragment_attribute(el) do
      nil -> false
      a -> match?({:ok, ^name, _}, Expressions.signature(a.value))
    end
  end

  defp defines?(_node, _name), do: false

  defp fragment_attribute(el),
    do: Enum.find(el.attributes, &(&1.name in ["th:fragment", "data-th-fragment"]))

  # The value of each parameter: arguments all by position, as many as
  # the signature has, or all by name.
  defp values({definition, _tree}, args) do
    {:ok, _name, params} = Expressions.signature(fragment_attribute(definition).value)

    cond do
      Enum.all?(args, &match?({nil, _}, &1)) and length(args) == length(params) ->
        {:ok, Map.new(Enum.zip(params, Enum.map(args, &elem(&1, 1))))}

      Enum.all?(args, &match?({name, _} when is_binary(name), &1)) ->
        {:ok, Map.new(args)}

      true ->
        :error
    end
  end

  ## Copies

  @whole ~r/\A\s*\$\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}\s*\z/
  @preprocessed ~r/__\$\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}__/

  defp bind(%Element{} = el, values, path) do
    attributes =
      for a <- el.attributes,
          a.name not in ["th:fragment", "data-th-fragment"],
          do: %{a | value: substitute(a, values)}

    %{el | attributes: attributes, origin: path || el.origin}
    |> Map.put(:children, Enum.map(el.children, &bind(&1, values, path)))
    |> choose()
  end

  defp bind(other, _values, _path), do: other

  defp substitute(%{name: name, value: value}, values) when is_binary(value) do
    if String.starts_with?(name, ["th:", "data-th-"]),
      do: substitute(value, values),
      else: value
  end

  defp substitute(%{value: value}, _values), do: value

  defp substitute(value, values) when is_binary(value) do
    with [_, p] <- Regex.run(@whole, value),
         {:ok, v} <- Map.fetch(values, p) do
      v
    else
      _ ->
        Regex.replace(@preprocessed, value, fn all, p ->
          (values[p] && Expressions.text(values[p])) || all
        end)
    end
  end

  # A `th:switch` of a text literal keeps its matching `th:case`.
  defp choose(el) do
    with %{value: v} <- attribute(el, "switch"),
         chosen when chosen != nil <- Expressions.text(v) do
      cases = for %Element{} = c <- el.children, a = attribute(c, "case"), do: {c, a.value}
      kept = kept(cases, chosen)
      dropped = Enum.map(cases, &elem(&1, 0)) -- kept

      children = for c <- el.children -- dropped, do: uncase(c, kept)

      %{el | attributes: el.attributes -- [attribute(el, "switch")], children: children}
    else
      _ -> el
    end
  end

  # The cases of the chosen literal, or else `*`.
  defp kept(cases, chosen) do
    case for {c, v} <- cases, Expressions.text(v) == chosen, do: c do
      [] -> for {c, v} <- cases, String.trim(v) == "*", do: c
      matching -> matching
    end
  end

  defp uncase(c, kept),
    do: if(c in kept, do: %{c | attributes: c.attributes -- [attribute(c, "case")]}, else: c)

  # `th:x` wins over `data-th-x`.
  defp attribute(el, name) do
    Enum.find(el.attributes, &(&1.name == "th:" <> name)) ||
      Enum.find(el.attributes, &(&1.name == "data-th-" <> name))
  end

  defp count(%Element{children: children}), do: 1 + Enum.sum(Enum.map(children, &count/1))
  defp count(_node), do: 1

  ## Diagnostics

  # Calls left at a limit, found again by their file and offset after
  # the tree is numbered anew (copies of one call are found together).
  defp diagnostics(_tree, []), do: []

  defp diagnostics(tree, limited) do
    by_place = Map.new(limited, fn {place, a, detail} -> {place, {a, detail}} end)

    for %Element{} = el <- Tree.nodes(tree),
        {a, detail} <- [by_place[{el.origin, el.offset}]],
        do: %UiDiagnostic{
          node: el.id,
          code: "limit_exceeded",
          detail: detail,
          line: a.line,
          column: a.column
        }
  end
end
