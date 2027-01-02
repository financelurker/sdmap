# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Outline do
  @moduledoc """
  What a file of JavaScript or TypeScript declares at its top level: its
  classes, interfaces, enums, types and namespaces with their members, and
  its functions and values. It names things as the file does; what a name
  of another file is, `SdmapJs.Module` and `SdmapJs.Resolver` tell.

  Declarations that TypeScript merges are one: two interfaces of one name,
  a class and the interface or namespace of its name, and the signatures of
  an overloaded function.

  Functions within functions are not part of it.
  """

  alias SdmapJs.{Module, Node, Scope, Tree}

  @typedoc """
  A value: a `const` of the file, a field, a member of an enum. `type` is
  the type as written, if it is.
  """
  @type field :: %{
          name: String.t(),
          type: String.t() | nil,
          access: [String.t()],
          annotations: [annotation()]
        }

  @typedoc """
  A function or method. `form` tells a getter and a setter of one name from
  each other, and what belongs to the class from what belongs to an object.
  A type is `nil` if none is written. `line` is that of its name.
  """
  @type function_ :: %{
          name: String.t(),
          kind: :function | :method | :constructor,
          form: :get | :set | :static | nil,
          parameters: [
            %{name: String.t() | nil, type: String.t() | nil, annotations: [annotation()]}
          ],
          returns: String.t() | nil,
          access: [String.t()],
          annotations: [annotation()],
          line: pos_integer()
        }

  @typedoc "A decorator: the name that it is called by, and its arguments, `nil` without `()`."
  @type annotation :: %{name: String.t(), arguments: [value()] | nil}

  @typedoc "A literal as data, or `{:code, text}` for anything else, as written."
  @type value ::
          String.t()
          | integer()
          | boolean()
          | nil
          | [value()]
          | %{String.t() => value()}
          | {:code, String.t()}

  @typedoc """
  A class, interface, enum, type or namespace. Its `name` has the names of
  the namespaces around it (`Outer.Inner`). `uses` are the names of the file that its
  code names, `types` those that it only names as a type.
  """
  @type unit :: %{
          name: String.t(),
          kind: :class | :interface | :enum | :type | :namespace,
          access: [String.t()],
          super: String.t() | nil,
          interfaces: [String.t()],
          type_parameters: [String.t()],
          type: String.t() | nil,
          fields: [field()],
          functions: [function_()],
          annotations: [annotation()],
          uses: [String.t()],
          types: [String.t()],
          line: pos_integer()
        }

  @typedoc "The units, and what the file holds outside of them."
  @type t :: %{
          units: [unit()],
          fields: [field()],
          functions: [function_()],
          uses: [String.t()],
          types: [String.t()]
        }

  @units [:class, :interface, :enum, :type_alias, :namespace]
  @members [:method, :getter, :setter, :constructor, :method_signature]
  @functions [:arrow, :function_expression]

  @doc """
  Reads the tree that `SdmapJs.parse_program/2` gave for `text`.

      iex> text = "export class Owner { constructor(private name: string) {} rename(to: string): void {} }"
      iex> {:ok, tree} = SdmapJs.parse_program(text, language: :typescript)
      iex> %{units: [owner]} = SdmapJs.Outline.read(tree, text)
      iex> {owner.name, owner.fields, Enum.map(owner.functions, & &1.name)}
      {"Owner", [%{name: "name", type: "string", access: ["private"], annotations: []}], ["constructor", "rename"]}
  """
  @spec read(Node.t(), String.t()) :: t()
  def read(%Node{kind: :statements, children: statements}, text) do
    lines = [0 | for({at, 1} <- :binary.matches(text, "\n"), do: at + 1)] |> List.to_tuple()
    context = %{text: text, lines: lines, prefix: ""}
    body = body(statements, context)

    %{
      units:
        body.units |> Enum.group_by(& &1.name) |> Enum.map(&merged/1) |> Enum.sort_by(& &1.line),
      fields: body.fields,
      functions: one_each(body.functions),
      uses: body.uses,
      types: body.types
    }
  end

  # The statements of a file or a namespace.
  defp body(statements, context) do
    {declared, others} =
      statements
      |> Enum.flat_map(&each/1)
      |> Enum.split_with(fn node -> unit(node) != nil or functions(node) != [] end)

    {units, functions} = Enum.split_with(declared, &(unit(&1) != nil))
    values = for s <- others, field <- values(s, context), do: field
    {uses, types} = Scope.free(others ++ functions)

    %{
      units: Enum.flat_map(units, &(&1 |> unit() |> units(context))),
      functions: for(node <- functions, f <- functions(node), do: function(f, context)),
      fields: values,
      uses: uses,
      types: types
    }
  end

  # `const a = …, b = …` as two statements.
  defp each(%Node{kind: :declaration, children: [_, _ | _] = declarators} = node),
    do: for(d <- declarators, do: %{node | children: [d], offset: d.offset, length: d.length})

  defp each(node), do: [node]

  ## Units

  # The node that declares a unit, with its name.
  defp unit(%Node{kind: kind, value: name} = node) when kind in @units and is_binary(name),
    do: {name, node, node.modifiers}

  defp unit(%Node{kind: :class, modifiers: modifiers} = node), do: {"default", node, modifiers}

  defp unit(%Node{kind: :export_default, children: [%Node{kind: :class_expression} = node]}),
    do: {node.value || "default", node, ["export"]}

  defp unit(%Node{
         kind: :declaration,
         children: [%Node{value: name, children: [%Node{kind: :class_expression} = node]}],
         modifiers: modifiers
       })
       when is_binary(name),
       do: {name, node, modifiers}

  defp unit(_), do: nil

  defp units({name, %Node{kind: :namespace} = node, modifiers}, context) do
    inner = %{context | prefix: context.prefix <> name <> "."}
    statements = for %Node{kind: :block, children: list} <- node.children, s <- list, do: s
    body = body(statements, inner)

    [
      name
      |> blank(:namespace, node, modifiers, context)
      |> Map.merge(Map.take(body, [:fields, :functions, :uses, :types]))
      | body.units
    ]
  end

  defp units({name, node, modifiers}, context) do
    {uses, types} = Scope.free([node])

    members =
      node.children ++
        for(%Node{kind: :type_literal} = t <- node.children, c <- t.children, do: c)

    [
      name
      |> blank(kind(node.kind), node, modifiers, context)
      |> Map.merge(%{
        super: heirs(node.children, :extends) |> List.first(),
        interfaces: heirs(node.types, :implements) ++ heirs(node.types, :extends),
        type_parameters: for(%Node{kind: :type_parameter, value: p} <- node.types, do: p),
        type: if(node.kind == :type_alias, do: written(List.first(node.children), context)),
        fields: Enum.flat_map(members, &fields(&1, node, context)),
        functions: for(m <- members, f <- member(m), do: function(f, context)),
        annotations: annotations(node, context),
        uses: uses -- [name],
        types: types -- [name]
      })
    ]
  end

  defp blank(name, kind, node, modifiers, context) do
    %{
      name: context.prefix <> name,
      kind: kind,
      access: access(modifiers),
      super: nil,
      interfaces: [],
      type_parameters: [],
      type: nil,
      fields: [],
      functions: [],
      annotations: [],
      uses: [],
      types: [],
      line: line(node, context)
    }
  end

  defp kind(:class_expression), do: :class
  defp kind(:type_alias), do: :type
  defp kind(kind), do: kind

  defp heirs(nodes, kind) do
    for %Node{kind: ^kind, children: heirs} <- nodes,
        %Node{children: [heir | _]} <- heirs,
        name = heir(heir),
        do: name
  end

  # Of a mixin, `Base(Other)`, what it is called by.
  defp heir(%Node{kind: :call, children: [callee | _]}), do: heir(callee)
  defp heir(node), do: Tree.path(node)

  # What is merged is of the kind that says most.
  @kinds [:class, :enum, :interface, :namespace, :type]

  defp merged({_name, [unit]}), do: %{unit | functions: one_each(unit.functions)}

  defp merged({_name, units}) do
    [first | _] = units = Enum.sort_by(units, &Enum.find_index(@kinds, fn k -> k == &1.kind end))
    all = fn key -> units |> Enum.flat_map(&Map.fetch!(&1, key)) |> Enum.uniq() end

    %{
      first
      | access: all.(:access) |> Enum.sort(),
        super: Enum.find_value(units, & &1.super),
        interfaces: all.(:interfaces),
        fields: :fields |> all.() |> Enum.uniq_by(& &1.name),
        functions: :functions |> all.() |> one_each(),
        uses: all.(:uses),
        types: all.(:types),
        line: units |> Enum.map(& &1.line) |> Enum.min()
    }
  end

  # Of the signatures of an overloaded function, the last is that of its code.
  defp one_each(functions) do
    functions
    |> Enum.reverse()
    |> Enum.uniq_by(&{&1.name, &1.form})
    |> Enum.reverse()
  end

  ## Members

  defp member(%Node{kind: kind} = node) when kind in @members, do: [{node, node, node.value}]

  # A field that holds a function is called like a method.
  defp member(%Node{kind: :field} = field) do
    case List.last(field.children) do
      %Node{kind: kind} = function when kind in @functions -> [{field, function, field.value}]
      _ -> []
    end
  end

  defp member(_), do: []

  defp fields(%Node{kind: kind, value: name} = node, _owner, context)
       when kind in [:field, :property_signature] and is_binary(name),
       do: if(member(node) == [], do: [field(node, context)], else: [])

  defp fields(%Node{kind: :enum_member, value: name}, owner, _context),
    do: [%{name: name, type: owner.value, access: ["public", "static"], annotations: []}]

  # `constructor(private http: HttpClient)` declares a field.
  defp fields(%Node{kind: :constructor, children: children}, _owner, context) do
    for %Node{kind: :parameter, value: name, modifiers: modifiers} = p <- children,
        is_binary(name),
        Enum.any?(modifiers, &(&1 in ~w(public private protected readonly override))),
        do: field(p, context)
  end

  defp fields(_, _owner, _context), do: []

  defp field(node, context) do
    %{
      name: node.value,
      type: written(List.first(node.types), context),
      access: member_access(node),
      annotations: annotations(node, context)
    }
  end

  defp values(
         %Node{kind: :declaration, children: declarators, modifiers: modifiers} = node,
         context
       ) do
    for %Node{types: types} = declarator <- declarators,
        names = Module.declared(%{node | children: [declarator]}),
        name <- names do
      type = if names == [declarator.value], do: List.first(types)
      %{name: name, type: written(type, context), access: access(modifiers), annotations: []}
    end
  end

  defp values(%Node{kind: :export_default, children: [value]}, _context)
       when value.kind != :identifier,
       do: [%{name: "default", type: nil, access: ["public"], annotations: []}]

  defp values(_, _context), do: []

  ## Functions

  # The functions that a statement declares: {what names it, the function, its name}.
  defp functions(%Node{kind: :function} = node), do: [{node, node, node.value || "default"}]

  defp functions(%Node{kind: :export_default, children: [%Node{kind: kind} = node]} = export)
       when kind in @functions,
       do: [{%{export | modifiers: ["export"]}, node, node.value || "default"}]

  defp functions(
         %Node{
           kind: :declaration,
           children: [%Node{value: name, children: [%Node{kind: kind} = function]}]
         } = node
       )
       when is_binary(name) and kind in @functions,
       do: [{node, function, name}]

  defp functions(_), do: []

  defp function({named, node, name}, context) do
    kind =
      case named.kind do
        :constructor -> :constructor
        kind when kind in @members or kind == :field -> :method
        _ -> :function
      end

    %{
      name: name || "[…]",
      kind: kind,
      form: form(named),
      parameters: for(%Node{kind: :parameter} = p <- node.children, do: parameter(p, context)),
      returns: node |> result() |> written(context),
      access: if(kind == :function, do: access(named.modifiers), else: member_access(named)),
      annotations: annotations(named, context),
      line: line(named, context)
    }
  end

  defp form(%Node{kind: :getter}), do: :get
  defp form(%Node{kind: :setter}), do: :set
  defp form(%Node{modifiers: modifiers}), do: if("static" in modifiers, do: :static)

  defp parameter(node, context) do
    %{
      name: node.value,
      type: written(List.first(node.types), context),
      annotations: annotations(node, context)
    }
  end

  defp result(node), do: Enum.find(node.types, &(&1.kind != :type_parameter))

  ## Words before a name

  @words ~w(abstract async declare readonly static)

  defp access(modifiers) do
    Enum.sort(
      for(m <- modifiers, m in @words, do: m) ++
        if("export" in modifiers, do: ["public"], else: [])
    )
  end

  # What does not say otherwise can be used from everywhere.
  defp member_access(%Node{modifiers: modifiers, value: name}) do
    visible =
      cond do
        is_binary(name) and String.starts_with?(name, "#") -> "private"
        "private" in modifiers -> "private"
        "protected" in modifiers -> "protected"
        true -> "public"
      end

    Enum.sort([visible | for(m <- modifiers, m in @words, do: m)])
  end

  ## Decorators

  defp annotations(node, context) do
    for %Node{kind: :decorator, children: [what]} <- node.children,
        name = name(what),
        do: %{name: name, arguments: arguments(what, context)}
  end

  defp name(%Node{kind: :call, children: [callee | _]}), do: Tree.path(callee)
  defp name(node), do: Tree.path(node)

  defp arguments(%Node{kind: :call, children: [_ | arguments]}, context),
    do: Enum.map(arguments, &value(&1, context))

  defp arguments(_, _context), do: nil

  defp value(%Node{kind: kind, value: value}, _context) when kind in [:string, :boolean],
    do: value

  defp value(%Node{kind: :null}, _context), do: nil
  defp value(%Node{kind: :template, value: [text]}, _context), do: text

  defp value(%Node{kind: :array, children: list}, context),
    do: for(%Node{} = item <- list, do: value(item, context))

  defp value(%Node{kind: :object, children: properties} = node, context) do
    pairs = Enum.map(properties, &pair(&1, context))
    if nil in pairs, do: {:code, written(node, context)}, else: Map.new(pairs)
  end

  defp value(%Node{kind: :number, value: text} = node, context) do
    case Integer.parse(text) do
      {number, ""} -> number
      _ -> {:code, written(node, context)}
    end
  end

  defp value(node, context), do: {:code, written(node, context)}

  defp pair(%Node{kind: :property, value: how, children: [key, value]}, context)
       when how in [:init, :shorthand] and key.kind in [:identifier, :string],
       do: {key.value, value(value, context)}

  defp pair(_, _context), do: nil

  ## Texts and lines

  defp written(nil, _context), do: nil

  # As in the source, on one line.
  defp written(node, context) do
    context.text
    |> binary_part(node.offset, node.length)
    |> String.replace(~r{/\*.*?\*/|(?<=\n)\s*//[^\n]*}s, "")
    |> String.split()
    |> Enum.join(" ")
  end

  defp line(node, context), do: search(context.lines, node.offset, 0, tuple_size(context.lines))

  # How many lines begin at the offset or before.
  defp search(_lines, _at, low, high) when high - low <= 1, do: high

  defp search(lines, at, low, high) do
    middle = div(low + high, 2)

    if elem(lines, middle) <= at,
      do: search(lines, at, middle, high),
      else: search(lines, at, low, middle)
  end
end
