# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Scope do
  @moduledoc """
  Which names code takes from around it: those that it uses and does not
  declare itself, and where.
  """

  alias SdmapJs.{Module, Node}

  @functions [
    :function,
    :function_expression,
    :arrow,
    :method,
    :getter,
    :setter,
    :constructor,
    :static_block,
    :call_signature,
    :construct_signature,
    :method_signature,
    :function_type,
    :constructor_type
  ]

  # These hold the statements of a scope, or its variable.
  @blocks [:block, :case, :default_case, :for, :for_in, :for_of, :catch, :switch]

  @doc """
  The names that the nodes use as code and those that they use only as types,
  each sorted. Of a dotted name, it is the first part.

      iex> text = "function f(a, {b: c}) { let d: D = a; var e; return g(d, c, e, {h: i, j}) as ns.K }"
      iex> {:ok, tree} = SdmapJs.parse_program(text, language: :typescript)
      iex> SdmapJs.Scope.free(tree.children)
      {["g", "i", "j"], ["D", "ns"]}
  """
  @spec free([Node.t()]) :: {[String.t()], [String.t()]}
  def free(nodes) do
    {code, types} = walk(nodes, {%{}, %{}}, {%{}, %{}})
    {code |> Map.keys() |> Enum.sort(), (Map.keys(types) -- Map.keys(code)) |> Enum.sort()}
  end

  @doc """
  The names that a whole file uses and does not declare, so those that it
  imports and those that are always there: how often each occurs, as code or
  as a type, and the offset of the first place.

      iex> {:ok, tree} = SdmapJs.parse_program("import {a} from 'b'; let c = a(); fetch(c, a)")
      iex> SdmapJs.Scope.outside(tree)
      %{"a" => {2, 29}, "fetch" => {1, 34}}
  """
  @spec outside(Node.t()) :: %{String.t() => {pos_integer(), non_neg_integer()}}
  def outside(%Node{kind: :statements, children: statements}) do
    {names, types} = declared(statements)
    {code, types} = walk(statements, {put(%{}, names), put(%{}, names ++ types)}, {%{}, %{}})
    Map.merge(code, types, fn _, {n, at}, {m, other} -> {n + m, min(at, other)} end)
  end

  defp walk([], _bound, found), do: found
  defp walk([nil | rest], bound, found), do: walk(rest, bound, found)
  defp walk([node | rest], bound, found), do: walk(rest, bound, visit(node, bound, found))

  defp visit(%Node{kind: :identifier, value: name} = node, {code, _}, found),
    do: code(name, node.offset, code, found)

  defp visit(%Node{kind: :jsx_element, value: name} = node, {code, _} = bound, found) do
    # Small letters name an element of HTML.
    found = if component?(name), do: code(first(name), node.offset, code, found), else: found
    parts(node, bound, found)
  end

  defp visit(%Node{kind: :type_query, value: name} = node, {code, _} = bound, found) do
    found =
      if is_map_key(code, first(name)),
        do: found,
        else: type(first(name), node.offset, %{}, found)

    parts(node, bound, found)
  end

  defp visit(%Node{kind: :type_reference, value: name} = node, {_, types} = bound, found)
       when is_binary(name),
       do: parts(node, bound, type(first(name), node.offset, types, found))

  # The name of a property is not used, unless it stands for the value too.
  defp visit(%Node{kind: :property, value: :init, children: [_ | values]}, bound, found),
    do: walk(values, bound, found)

  defp visit(%Node{kind: :property, value: :shorthand, children: [name | _]}, bound, found),
    do: visit(name, bound, found)

  # What a class implements or an interface extends leaves nothing in the
  # code that runs.
  defp visit(%Node{kind: :interface} = node, bound, found) do
    types =
      Enum.map(node.types, &if(&1.kind == :extends, do: %{&1 | kind: :implements}, else: &1))

    parts(%{node | types: types}, with_types(node, bound), found)
  end

  defp visit(%Node{kind: kind, children: heirs}, {_, types}, found)
       when kind == :implements do
    for %Node{children: [heir | _], types: inner} <- heirs, reduce: found do
      found ->
        found =
          if name = SdmapJs.Tree.path(heir),
            do: type(first(name), heir.offset, types, found),
            else: found

        walk(inner, {%{}, types}, found)
    end
  end

  defp visit(%Node{kind: kind} = node, bound, found) when kind in @functions do
    {code, types} = with_types(node, bound)
    own = for %Node{kind: :parameter} = p <- node.children, name <- bound(p), do: name
    own = if kind == :function_expression, do: [node.value | own], else: own
    own = own ++ for(%Node{kind: :block} = b <- node.children, name <- hoisted(b), do: name)
    parts(node, {put(code, own), types}, found)
  end

  defp visit(%Node{kind: kind} = node, {code, types}, found) when kind in @blocks do
    {names, type_names} = declared(node.children)
    parts(node, {put(code, names), put(types, type_names)}, found)
  end

  defp visit(%Node{kind: :class_expression} = node, bound, found) do
    {code, types} = with_types(node, bound)
    parts(node, {put(code, [node.value]), put(types, [node.value])}, found)
  end

  defp visit(%Node{} = node, bound, found), do: parts(node, with_types(node, bound), found)

  defp parts(node, bound, found),
    do: walk(node.types, bound, walk(node.children, bound, found))

  # `<T>`, `infer T` and the key of a mapped type are names of their own.
  defp with_types(node, {code, types}) do
    own =
      for %Node{kind: kind, value: name} when kind in [:type_parameter, :infer_type] <-
            node.types ++ node.children,
          do: name

    {code, put(types, own)}
  end

  # The names that statements declare for the block that they stand in.
  defp declared(statements) do
    for %Node{} = statement <- statements, reduce: {[], []} do
      {names, types} ->
        own = Module.declared(statement) ++ bound(statement)
        types = if statement.kind in [:declaration, :function], do: types, else: own ++ types
        {own ++ names, types}
    end
  end

  # `var` counts for the whole function.
  defp hoisted(%Node{kind: kind}) when kind in @functions, do: []
  defp hoisted(%Node{kind: kind}) when kind in [:class, :class_expression], do: []

  defp hoisted(%Node{kind: :declaration, value: "var"} = node),
    do: Module.declared(node) ++ below(node)

  defp hoisted(node), do: below(node)

  defp below(node), do: for(%Node{} = child <- node.children, name <- hoisted(child), do: name)

  defp bound(%Node{kind: :parameter, value: name}) when is_binary(name), do: [name]
  defp bound(%Node{kind: :declarator} = node), do: Module.bound(node)
  defp bound(%Node{kind: :parameter, children: children}), do: Module.bound_in(children)
  defp bound(_), do: []

  defp put(map, names), do: for(name <- names, is_binary(name), into: map, do: {name, true})

  defp code(name, at, bound, {code, types}),
    do: if(is_map_key(bound, name), do: {code, types}, else: {count(code, name, at), types})

  defp type(name, at, bound, {code, types}),
    do: if(is_map_key(bound, name), do: {code, types}, else: {code, count(types, name, at)})

  defp count(found, name, at),
    do: Map.update(found, name, {1, at}, fn {n, first} -> {n + 1, min(at, first)} end)

  defp component?(name),
    do: is_binary(name) and (name =~ ~r/\A[^a-z]/ or String.contains?(name, "."))

  defp first(name), do: name |> String.split(".", parts: 2) |> hd()
end
