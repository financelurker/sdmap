# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Constructs do
  @moduledoc """
  Which constructs a file of JavaScript or TypeScript holds, by their names in
  the catalog of constructs (`plugins/js/priv/catalog/typescript.tsv`), and how
  often: its syntax, what it takes from packages, and the names that are
  always there, such as `fetch`.

  What is only a part of another construct, such as a case of a `switch`, and
  what has no meaning of its own, such as parentheses, is not counted. Nor are
  members, such as `subscribe`: whose they are depends on the type of their
  object.
  """

  alias SdmapJs.{Module, Node, Scope, Tree}

  @typedoc """
  The area and the name of a construct. The area is `lib` for a name that is
  always there, and the package as written for one that is from there.
  """
  @type construct :: {area :: String.t(), name :: String.t()}

  @syntax %{
    array: "ArrayLiteralExpression",
    array_pattern: "ArrayBindingPattern",
    arrow: "ArrowFunction",
    assign: "BinaryExpression",
    await: "AwaitExpression",
    binary: "BinaryExpression",
    break: "BreakStatement",
    call: "CallExpression",
    class: "ClassDeclaration",
    class_expression: "ClassExpression",
    computed: "ComputedPropertyName",
    conditional: "ConditionalExpression",
    constructor: "Constructor",
    continue: "ContinueStatement",
    declaration: "VariableDeclarationList",
    decorator: "Decorator",
    do: "DoStatement",
    enum: "EnumDeclaration",
    expression_statement: "ExpressionStatement",
    field: "PropertyDeclaration",
    for: "ForStatement",
    for_in: "ForInStatement",
    for_of: "ForOfStatement",
    function: "FunctionDeclaration",
    function_expression: "FunctionExpression",
    getter: "GetAccessor",
    if: "IfStatement",
    import: "ImportDeclaration",
    import_equals: "ImportEqualsDeclaration",
    index: "ElementAccessExpression",
    interface: "InterfaceDeclaration",
    jsx_element: "JsxElement",
    labeled: "LabeledStatement",
    member: "PropertyAccessExpression",
    meta: "MetaProperty",
    method: "MethodDeclaration",
    namespace: "ModuleDeclaration",
    new: "NewExpression",
    object: "ObjectLiteralExpression",
    object_pattern: "ObjectBindingPattern",
    return: "ReturnStatement",
    sequence: "BinaryExpression",
    setter: "SetAccessor",
    static_block: "ClassStaticBlockDeclaration",
    switch: "SwitchStatement",
    tagged: "TaggedTemplateExpression",
    throw: "ThrowStatement",
    try: "TryStatement",
    type_alias: "TypeAliasDeclaration",
    while: "WhileStatement",
    with: "WithStatement",
    yield: "YieldExpression"
  }

  @doc """
  Counts the constructs of a file, with the offset of the first place of each.

      iex> {:ok, tree} = SdmapJs.parse_program("import {of} from 'rxjs'; async () => { await of(1); fetch('/a') }")
      iex> found = SdmapJs.Constructs.count(tree, SdmapJs.Module.read(tree))
      iex> for key <- [{"rxjs", "of"}, {"lib", "fetch"}, {"typescript/syntax", "CallExpression"}], do: found[key]
      [{1, 45}, {1, 52}, {2, 45}]
  """
  @spec count(Node.t(), Module.t()) :: %{construct() => {pos_integer(), non_neg_integer()}}
  def count(tree, module) do
    taken =
      for %{how: :import} = import <- module.imports,
          {there, here} <- import.names,
          into: %{},
          do: {here, {import.source, there}}

    syntax =
      Tree.reduce(tree, %{}, fn node, found ->
        node |> names() |> Enum.reduce(found, &add(&2, &1, node.offset))
      end)

    for {name, found} <- Scope.outside(tree), into: syntax do
      {Map.get(taken, name, {"lib", name}), found}
    end
  end

  defp add(found, name, at),
    do: Map.update(found, name, {1, at}, fn {n, first} -> {n + 1, min(at, first)} end)

  defp names(node) do
    syntax = for name <- syntax(node), do: {"typescript/syntax", name}
    words = for word <- words(node), do: {"typescript/keyword", word}
    if node.optional, do: [{"typescript/token", "?."} | syntax ++ words], else: syntax ++ words
  end

  defp syntax(%Node{kind: :unary, value: "delete"}), do: ["DeleteExpression"]
  defp syntax(%Node{kind: :unary, value: "typeof"}), do: ["TypeOfExpression"]
  defp syntax(%Node{kind: :unary, value: "void"}), do: ["VoidExpression"]
  defp syntax(%Node{kind: :unary}), do: ["PrefixUnaryExpression"]
  defp syntax(%Node{kind: :update, value: {:postfix, _}}), do: ["PostfixUnaryExpression"]
  defp syntax(%Node{kind: :update}), do: ["PrefixUnaryExpression"]
  defp syntax(%Node{kind: :template, children: [_ | _]}), do: ["TemplateExpression"]

  # Within an object, `...` takes over fields, otherwise elements.
  defp syntax(%Node{kind: :object} = node),
    do: ["ObjectLiteralExpression" | spread(node, "SpreadAssignment")]

  defp syntax(%Node{kind: kind} = node) when kind in [:array, :call, :new],
    do: [@syntax[kind] | spread(node, "SpreadElement")]

  defp syntax(%Node{kind: kind}), do: List.wrap(@syntax[kind])

  defp spread(node, name), do: for(%Node{kind: :spread} <- node.children, do: name)

  # Words that change what a construct does and have no node of their own.
  defp words(%Node{kind: :declaration, value: value}) when value in ["using", "await using"],
    do: ["using"]

  defp words(%Node{kind: :super}), do: ["super"]
  defp words(%Node{kind: :this}), do: ["this"]

  defp words(%Node{modifiers: modifiers}),
    do: for(word <- modifiers, word in ["async", "accessor", "defer"], do: word)
end
