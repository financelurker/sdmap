# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Module do
  @moduledoc """
  What a file takes from other files and gives to them: the imports and
  exports of JavaScript and TypeScript, in the tree of
  `SdmapJs.parse_program/2`.

  It names files as the code does (`./owner.service`). Which file that is
  depends on the project, so whoever knows the project says it.
  """

  alias SdmapJs.{Node, Tree}

  @enforce_keys [:imports, :exports, :stars]
  defstruct [:imports, :exports, :stars]

  @typedoc """
  A place where the file names another one:

    * `source`: the other file, as written
    * `names`: what it takes, as `{name there, name here}`; `"default"` and
      `"*"` (the whole module) stand for themselves. Empty if it only runs
      the other file, and for a `:lazy`, `:require` or `:worker` one
    * `how`: `:import`; `:export` if it only hands on what it takes, whose
      names here are those it exports; `:lazy` for `import(…)`, which loads the
      file when the code gets there; `:require` for `require(…)`;
      `:type` for a type `import("…")`; `:worker` for `new Worker(new URL(…, import.meta.url))`, which runs
      the file beside this one
    * `type`: whether it is only there for types, so that nothing of it is
      left when the code runs
    * `offset`: where it is written
  """
  @type import :: %{
          source: String.t(),
          names: [{String.t(), String.t()}],
          how: :import | :export | :lazy | :require | :type | :worker,
          type: boolean(),
          offset: non_neg_integer()
        }

  @typedoc """
  What an exported name stands for: a name of this file, or one of another
  file. An `export default` of a value without a name is the name `default`.
  """
  @type export :: {:local, String.t()} | {:from, String.t(), String.t()}

  @typedoc """
  The imports in the order of the code, the exports by name, and the files
  whose exports are all handed on (`export * from`).
  """
  @type t :: %__MODULE__{
          imports: [import()],
          exports: %{String.t() => export()},
          stars: [String.t()]
        }

  @doc """
  Reads the imports and exports of a file.

      iex> {:ok, tree} = SdmapJs.parse_program("import {A as B} from './a'; export {B}; export * from './c'")
      iex> module = SdmapJs.Module.read(tree)
      iex> Enum.map(module.imports, &{&1.how, &1.source, &1.names})
      [{:import, "./a", [{"A", "B"}]}, {:export, "./c", []}]
      iex> {module.exports, module.stars}
      {%{"B" => {:from, "./a", "A"}}, ["./c"]}
  """
  @spec read(Node.t()) :: t()
  def read(%Node{kind: :statements, children: statements} = program) do
    imports = Enum.flat_map(statements, &stated/1) ++ inside(program)

    # What the file hands on under the name that it gave it itself.
    taken =
      for %{how: how, names: names, source: source} when how != :export <- imports,
          {there, here} <- names,
          into: %{},
          do: {here, {:from, source, there}}

    exports =
      for {name, to} <- Enum.flat_map(statements, &exported/1), into: %{} do
        case to do
          {:local, local} -> {name, Map.get(taken, local, to)}
          _ -> {name, to}
        end
      end

    %__MODULE__{
      imports: Enum.sort_by(imports, & &1.offset),
      exports: exports,
      stars:
        for(
          %Node{kind: :export, value: source, children: children, modifiers: ["*" | _]} <-
            statements,
          specifiers(children) == [],
          do: source
        )
    }
  end

  ## Imports

  defp stated(%Node{kind: :import} = node), do: [taken(node, :import, node.value)]

  defp stated(%Node{kind: :export, value: source} = node) when is_binary(source),
    do: [taken(node, :export, source)]

  defp stated(%Node{kind: :import_equals, children: [%Node{kind: :require} = file]} = node) do
    import = taken(node, :import, file.value)
    [%{import | names: [{"*", node.value}]}]
  end

  defp stated(_), do: []

  defp taken(node, how, source) do
    specifiers = specifiers(node.children)

    %{
      source: source,
      names: for(s <- specifiers, do: s.value),
      how: how,
      type:
        "type" in node.modifiers or
          (specifiers != [] and Enum.all?(specifiers, &("type" in &1.modifiers))),
      offset: node.offset
    }
  end

  defp specifiers(children),
    do:
      for(%Node{kind: k} = c when k in [:import_specifier, :export_specifier] <- children, do: c)

  # Those within the code, wherever they stand.
  defp inside(program) do
    program
    |> Tree.reduce([], fn node, found ->
      case loaded(node) do
        {how, source} -> [found(how, source, node) | found]
        nil -> found
      end
    end)
  end

  defp found(how, source, node),
    do: %{source: source, names: [], how: how, type: how == :type, offset: node.offset}

  defp loaded(%Node{kind: :call, children: [%Node{kind: :import_function} | args]}),
    do: file(:lazy, args)

  defp loaded(%Node{kind: :call, children: [%Node{kind: :identifier, value: "require"} | args]}),
    do: file(:require, args)

  defp loaded(%Node{kind: :new, children: [%Node{kind: :identifier, value: name}, url | _]})
       when name in ["Worker", "SharedWorker"] do
    with %Node{kind: :new, children: [%Node{value: "URL"}, file, %Node{} = base]} <- url,
         %Node{kind: :member, value: "url", children: [%Node{kind: :meta}]} <- base,
         do: file(:worker, [file]),
         else: (_ -> nil)
  end

  defp loaded(%Node{kind: :import_type, children: [%Node{children: [file]} | _]}),
    do: file(:type, [file])

  defp loaded(_), do: nil

  defp file(how, [%Node{} = file | _]),
    do: if(source = Tree.constant_string(file), do: {how, source})

  defp file(_, _), do: nil

  ## Exports

  defp exported(%Node{kind: :export, value: source, children: children}) do
    for %Node{value: {there, here}} <- specifiers(children),
        do: {here, if(source, do: {:from, source, there}, else: {:local, there})}
  end

  defp exported(%Node{kind: :export_default, children: [value | _]}) do
    name = if value.kind == :identifier, do: value.value, else: "default"
    [{"default", {:local, name}}]
  end

  defp exported(%Node{modifiers: modifiers} = node) do
    cond do
      "export" not in modifiers -> []
      "default" in modifiers -> [{"default", {:local, node.value || "default"}}]
      true -> for name <- declared(node), do: {name, {:local, name}}
    end
  end

  @doc """
  The names that a statement declares in its file.

      iex> {:ok, tree} = SdmapJs.parse_program("const {a, b: [c]} = f(), d = 1")
      iex> Enum.flat_map(tree.children, &SdmapJs.Module.declared/1)
      ["a", "c", "d"]
  """
  @spec declared(Node.t()) :: [String.t()]
  def declared(%Node{kind: :declaration, children: declarators}),
    do: Enum.flat_map(declarators, &bound/1)

  def declared(%Node{kind: kind, value: name})
      when kind in [:class, :function, :interface, :type_alias, :enum, :namespace, :import_equals] and
             is_binary(name),
      do: [name]

  def declared(_), do: []

  @doc false
  # The names that a variable or a part of a pattern declares.
  @spec bound(Node.t()) :: [String.t()]
  def bound(%Node{kind: kind, value: name}) when kind in [:declarator, :binding] and name != nil,
    do: [name]

  def bound(%Node{children: children}), do: bound_in(children)

  @doc false
  # Those of the first pattern: what follows it is its default.
  @spec bound_in([Node.t() | nil]) :: [String.t()]
  def bound_in(children) do
    case Enum.find(children, &(&1 != nil and &1.kind in [:object_pattern, :array_pattern])) do
      nil -> []
      pattern -> for %Node{} = binding <- pattern.children, name <- bound(binding), do: name
    end
  end
end
