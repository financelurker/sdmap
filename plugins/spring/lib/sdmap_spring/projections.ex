# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Projections do
  @moduledoc """
  Projections: classes of the artifact that hold values read from an
  entity instead of the entity itself. Each gets a `derives` link to the
  entity (UML: an abstraction «derive»), with the attribute `fields`: each
  of its properties and the path of entity fields it is derived from
  (`customerName` → `customer.name`), and, where the property is computed
  rather than copied, the `expression` it is computed by, with one entry
  for each path the expression reads. Properties that resolve to no path
  are left out.

  The projections come from:

    * **Repository methods** that return a projection instead of their
      entity (`List<OrderSummary>`, `Optional<…>`, `Page<…>` …):
      * without a query (or with one that selects the entity, also `from
        Order o` without a `select`), by name:
        an interface's getters, resolved the way Spring resolves them (a
        field, else a field whose name starts the property and, in its
        class, the rest); a getter with `@Value("\#{target.…}")` (an open
        projection) by the fields its expressions read from `target`; a class
        or record by the parameter names of its constructor (the one with
        `@PersistenceCreator`, else the only one with parameters); a
        getter that returns another projection interface for an
        association (`CustomerView getCustomer()`) makes that projection
        derive from the association's entity, up to three levels;
      * with a JPQL constructor expression (`select new x.Dto(o.number,
        c.name) from Order o join o.customer c`), by position: each
        argument to the constructor parameter at its place, its paths
        through the aliases of the query to the fields of the entities;
      * with aliases (`select o.number as number …`, or native SQL
        `select first_name as firstName …`), an interface's getters by
        alias, a column of native SQL to the entity field it maps to
        (the `maps` link's `fields`). In native SQL a column without an
        alias counts by its name (`customer_id` for `getCustomerId()`), and
        `*` stands for the columns of the entity unless the query joins.
    * **JPQL constructor expressions** in queries the code runs through
      the `EntityManager` or a Hibernate `Session`.
    * **Dynamic projections**: the class constant passed to a repository
      method that takes the projection's `Class` (`findByStatus(s,
      OrderSummary.class)`), by name.

  A link is `heuristic: true` where properties are paired by name; a
  constructor expression pairs them by position. The text of queries and
  expressions is read, never evaluated.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSpel.{Node, Tree}
  alias SdmapSpring.Java

  @containers ~w(java.util.List java.util.Collection java.util.Set java.util.Optional
                 java.lang.Iterable java.util.stream.Stream org.springframework.data.domain.Page
                 org.springframework.data.domain.Slice org.springframework.data.domain.Window
                 org.springframework.data.util.Streamable reactor.core.publisher.Flux
                 reactor.core.publisher.Mono)
  @query "org.springframework.data.jpa.repository.Query"
  @value "org.springframework.beans.factory.annotation.Value"
  @persistence_creator "org.springframework.data.annotation.PersistenceCreator"
  @max_nesting 3
  @max_depth 3

  @typedoc """
  What a projection is found from: a method of a repository of the
  entity, a JPQL query the code runs, or a class constant passed to a
  dynamic projection of a repository of the entity.
  """
  @type source ::
          {:repository, entity :: String.t(), method :: Element.t()}
          | {:query, String.t()}
          | {:dynamic, entity :: String.t(), class :: String.t()}

  @typedoc """
  * `java`: the artifact's index; projections are its own classes,
    entities may also be bundled from its modules
  * `entities`: entity classes by entity name and by class name
  * `columns`: for each entity class, its fields by column name in lower
    case (from its `maps` links)
  """
  @type context :: %{
          java: Java.t(),
          entities: %{String.t() => String.t()},
          columns: %{String.t() => %{String.t() => String.t()}}
        }

  @doc "The `derives` links of the projections found from the `sources`."
  @spec links(context(), [source()]) :: [Link.t()]
  def links(ctx, sources) do
    entity_keys = ctx.entities |> Map.values() |> MapSet.new()
    ctx = Map.put(ctx, :entity_keys, entity_keys)

    sources
    |> Enum.flat_map(&derived(ctx, &1))
    |> Enum.group_by(fn {p, e, _, _} -> {p, e} end)
    |> Enum.flat_map(fn {{p, e}, found} -> link(ctx, p, e, found) end)
    |> Enum.sort_by(&Link.sort_key/1)
  end

  defp link(ctx, projection, entity, found) do
    fields =
      found
      |> Enum.flat_map(&elem(&1, 2))
      |> Enum.uniq()
      |> Enum.sort_by(&{&1["field"], &1["path"], &1["expression"] || ""})

    attrs = %{"fields" => fields}
    attrs = if Enum.any?(found, &elem(&1, 3)), do: Map.put(attrs, "heuristic", true), else: attrs
    from = ctx.java.classes[projection]
    to = ctx.java.types[entity]

    if fields == [] or from == nil or to == nil,
      do: [],
      else: [Link.new("derives", from.id, to.id, attrs)]
  end

  # {projection, entity, field entries, heuristic?} for a source.
  defp derived(ctx, {:repository, entity_key, method}) do
    case ctx.java.types[entity_key] do
      nil -> []
      entity -> from_method(ctx, projection(ctx, return_type(method), entity), entity, method)
    end
  end

  defp derived(ctx, {:query, text}) do
    case SdmapSql.Query.select(text) do
      %{constructor: name} = select when name != nil -> by_position(ctx, select)
      _ -> []
    end
  end

  defp derived(ctx, {:dynamic, entity_key, class_key}) do
    with %Element{} = entity <- ctx.java.types[entity_key],
         %Element{} = projection <- projection(ctx, class_key, entity) do
      by_name(ctx, projection, entity)
    else
      _ -> []
    end
  end

  defp from_method(ctx, projection, entity, method) do
    case query(method) do
      nil when projection != nil -> by_name(ctx, projection, entity)
      nil -> []
      {text, native?} -> from_query(ctx, projection, entity, SdmapSql.Query.select(text), native?)
    end
  end

  # An own class that is neither the entity nor another entity.
  defp projection(_ctx, nil, _entity), do: nil

  defp projection(ctx, name, entity) do
    class = ctx.java.classes[name]

    if class != nil and name != entity.key and not MapSet.member?(ctx.entity_keys, name) and
         class.attributes["kind"] in ["interface", "class", "record"],
       do: class
  end

  defp query(method) do
    case Enum.find(Java.annotations(method), &(&1["type"] == @query)) do
      nil -> nil
      a -> {Java.string(a, "value") || "", true in Java.values(a, "nativeQuery")}
    end
  end

  ## Queries

  defp from_query(_ctx, _projection, _entity, nil, _native?), do: []

  defp from_query(ctx, _projection, _entity, %{constructor: c} = select, false) when c != nil,
    do: by_position(ctx, select)

  defp from_query(_ctx, nil, _entity, _select, _native?), do: []

  defp from_query(ctx, projection, entity, select, native?) do
    cond do
      not native? and selects_root?(select) ->
        by_name(ctx, projection, entity)

      interface?(projection) ->
        by_alias(ctx, projection, entity, select, native?)

      true ->
        []
    end
  end

  # `select o from Order o`, or `from Order o`: the projection is filled
  # from the entity. Several values are read by their aliases instead.
  defp selects_root?(%{items: [], from: from}), do: match?([_], from)

  defp selects_root?(%{items: [%{expression: nil, paths: [[root]]}]} = select),
    do: Map.has_key?(aliases_of(select), root)

  defp selects_root?(_select), do: false

  defp aliases_of(select),
    do: Map.new(select.from, &{&1.alias || List.last(&1.name), &1.name})

  # A constructor expression: each argument to the parameter at its place.
  defp by_position(ctx, select) do
    with %Element{} = class <- constructed(ctx, select.constructor),
         names when is_list(names) <- constructor_names(ctx, class, length(select.items)) do
      resolve = jpql_resolver(ctx, select)

      select.items
      |> Enum.zip(names)
      |> Enum.flat_map(fn {item, name} -> entries(item, name, resolve) end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.map(fn {entity, fields} -> {class.key, entity, fields, false} end)
    else
      _ -> []
    end
  end

  # The class of a constructor expression: by its name, or else the only
  # own class with that simple name.
  defp constructed(ctx, name), do: ctx.java.classes[name] || only_named(ctx, name)

  defp only_named(ctx, name) do
    case for({k, c} <- ctx.java.classes, simple(k) == name, do: c) do
      [only] -> only
      _ -> nil
    end
  end

  # Aliases, or in native SQL also the names of columns, matched to an
  # interface's getters.
  defp by_alias(ctx, projection, entity, select, native?) do
    props =
      ctx.java |> Java.methods(projection) |> Enum.map(&property/1) |> Enum.reject(&is_nil/1)

    by_lower = Map.new(props, &{String.downcase(&1), &1})

    {items, resolve} =
      if native?,
        do: {native_items(ctx, entity, select), native_resolver(ctx, entity)},
        else: {select.items, jpql_resolver(ctx, select)}

    for item <- items,
        item.alias != nil,
        prop = by_lower[String.downcase(item.alias)],
        prop != nil,
        {e, entry} <- entries(item, prop, resolve) do
      {projection.key, e, [entry], true}
    end
  end

  # The values of native SQL under the name that Spring looks for a getter
  # by: the alias or the column, without underscores.
  defp native_items(ctx, entity, select) do
    for item <- Enum.flat_map(select.items, &columns(ctx, entity, select, &1)) do
      name = item.alias || if(item.expression == nil, do: List.last(hd(item.paths)))
      %{item | alias: name && String.replace(name, "_", "")}
    end
  end

  # `*` and `o.*` as the entity's columns; with a join, the columns may be
  # those of another table.
  defp columns(ctx, entity, select, %{expression: expression} = item) do
    cond do
      expression == nil or not String.ends_with?(expression, "*") ->
        [item]

      select.joins == [] and match?([_], select.from) ->
        for column <- ctx.columns |> Map.get(entity.key, %{}) |> Map.keys() |> Enum.sort(),
            do: %{alias: nil, paths: [[column]], expression: nil}

      true ->
        []
    end
  end

  # The entries of an item for a property: one with the path when the item
  # is a single path, else one for each path with the expression.
  defp entries(item, field, resolve) do
    resolved = item.paths |> Enum.map(resolve) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    case {item.expression, resolved} do
      {nil, [{e, path}]} ->
        [{e, %{"field" => field, "path" => path}}]

      {nil, _} ->
        []

      {expression, _} ->
        for {e, path} <- resolved,
            do: {e, %{"field" => field, "path" => path, "expression" => expression}}
    end
  end

  # Resolves a path of a JPQL query to {entity, field path}: through the
  # alias of a root entity or of a join, else, with a single root, from it.
  defp jpql_resolver(ctx, select) do
    roots =
      for %{name: name, alias: a} <- select.from,
          key = ctx.entities[Enum.join(name, ".")],
          key != nil,
          into: %{},
          do: {a || List.last(name), {key, []}}

    aliases =
      Enum.reduce(select.joins, roots, fn
        %{path: [a | rest], alias: alias}, acc when alias != nil ->
          case acc[a] do
            {key, prefix} -> Map.put(acc, alias, {key, prefix ++ rest})
            nil -> acc
          end

        _, acc ->
          acc
      end)

    single = if map_size(roots) == 1, do: roots |> Map.values() |> hd()

    fn [first | rest] = path ->
      found =
        case {aliases[first], single} do
          {{key, prefix}, _} -> {key, prefix ++ rest}
          {nil, {key, []}} -> {key, path}
          _ -> nil
        end

      with {key, [_ | _] = fields} <- found,
           %Element{} = entity <- ctx.java.types[key],
           true <- field?(ctx, entity, hd(fields)) do
        {key, Enum.join(fields, ".")}
      else
        _ -> nil
      end
    end
  end

  # Resolves a column of native SQL (`first_name`, `p.first_name`) to the
  # entity field it maps to.
  defp native_resolver(ctx, entity) do
    columns = Map.get(ctx.columns, entity.key, %{})

    fn path ->
      case columns[String.downcase(List.last(path))] do
        nil -> nil
        field -> {entity.key, field}
      end
    end
  end

  ## By name

  defp by_name(ctx, projection, entity, depth \\ 0) do
    entries =
      if interface?(projection),
        do: getter_entries(ctx, projection, entity),
        else: constructor_entries(ctx, projection, entity)

    own = if entries == [], do: [], else: [{projection.key, entity.key, entries, true}]
    own ++ nested(ctx, projection, entity, depth)
  end

  # A getter of an interface projection that returns another projection
  # interface for an association (`CustomerView getCustomer()`): that
  # projection derives from the association's entity, up to three levels.
  defp nested(_ctx, _projection, _entity, depth) when depth >= @max_nesting, do: []

  defp nested(ctx, projection, entity, depth) do
    if interface?(projection) do
      for m <- Java.methods(ctx.java, projection),
          prop = property(m),
          prop != nil and spel(m) == nil,
          [_ | _] = path <- [path(ctx, entity, prop, 0)],
          %Element{} = target <- [path_class(ctx, entity, path)],
          MapSet.member?(ctx.entity_keys, target.key),
          %Element{} = inner <- [projection(ctx, return_type(m), target)],
          interface?(inner),
          found <- by_name(ctx, inner, target, depth + 1),
          do: found
    else
      []
    end
  end

  # The class at the end of a path of fields.
  defp path_class(ctx, class, path) do
    Enum.reduce_while(path, class, fn name, current ->
      with %{} = field <- fields(ctx, current)[name],
           %Element{} = next <- ctx.java.types[Java.element_type(field)] do
        {:cont, next}
      else
        _ -> {:halt, nil}
      end
    end)
  end

  defp getter_entries(ctx, projection, entity) do
    for m <- Java.methods(ctx.java, projection),
        prop = property(m),
        prop != nil,
        entry <- getter(ctx, m, prop, entity),
        do: entry
  end

  defp getter(ctx, method, prop, entity) do
    case spel(method) do
      nil ->
        case path(ctx, entity, prop, 0) do
          nil -> []
          path -> [%{"field" => prop, "path" => Enum.join(path, ".")}]
        end

      expression ->
        open_entries(ctx, prop, expression, entity)
    end
  end

  defp constructor_entries(ctx, class, entity) do
    case constructor_names(ctx, class, nil) do
      nil ->
        []

      names ->
        for name <- names,
            path = path(ctx, entity, name, 0),
            path != nil,
            do: %{"field" => name, "path" => Enum.join(path, ".")}
    end
  end

  # The parameter names of the constructor that Spring uses: with `arity`,
  # the only one with that many parameters; else the one annotated with
  # `@PersistenceCreator`, or the only one with parameters. A record's
  # components stand in for names the class file does not record.
  defp constructor_names(ctx, class, arity) do
    constructors =
      for m <- Java.methods(ctx.java, class),
          Java.method_name(m) == "<init>",
          params = m.attributes["parameters"] || [],
          params != [],
          arity == nil or length(params) == arity,
          do: m

    case chosen(constructors) do
      nil -> nil
      m -> m.attributes["parameter_names"] || components(class, m)
    end
  end

  defp chosen(constructors) do
    case {constructors, Enum.filter(constructors, &creator?/1)} do
      {_, [one]} -> one
      {[one], _} -> one
      _ -> nil
    end
  end

  defp creator?(m), do: Enum.any?(Java.annotations(m), &(&1["type"] == @persistence_creator))

  defp components(%{attributes: %{"kind" => "record"} = a}, m) do
    names =
      for f <- a["fields"] || [], "static" not in (f["access"] || []), do: f["name"]

    if length(names) == length(m.attributes["parameters"] || []), do: names
  end

  defp components(_class, _m), do: nil

  ## Open projections

  # The text of a getter's `@Value`, which makes the projection open.
  defp spel(method) do
    with %{} = a <- Enum.find(Java.annotations(method), &(&1["type"] == @value)),
         do: Java.string(a, "value")
  end

  # The paths read from `target` in the expressions of a text; nothing for
  # one that does not parse.
  defp open_entries(ctx, prop, text, entity) do
    parts =
      case SdmapSpel.parse_template(text) do
        {:ok, %{diagnostics: [], parts: parts}} -> parts
        _ -> []
      end

    paths =
      for %{kind: :expression, node: node} <- parts,
          steps <- target_steps(node),
          [_ | _] = path <- [target_path(ctx, entity, steps)],
          uniq: true,
          do: path

    for path <- paths do
      entry = %{"field" => prop, "path" => Enum.join(path, ".")}
      if copy?(parts, path), do: entry, else: Map.put(entry, "expression", text)
    end
  end

  # Whether the text is nothing but the read of the path.
  defp copy?([%{kind: :expression, node: node}], path),
    do: Tree.property_path(node) == ["target" | path]

  defp copy?(_parts, _path), do: false

  # The steps after `target` in each chain that starts with it. Inside a
  # selection or projection, a name is read from the items instead.
  defp target_steps(%Node{kind: kind}) when kind in [:selection, :projection], do: []

  defp target_steps(%Node{
         kind: :compound,
         children: [%Node{kind: :property, value: "target"} | steps]
       }),
       do: [steps | Enum.flat_map(steps, &target_steps/1)]

  defp target_steps(%Node{children: children}),
    do: children |> Enum.reject(&is_nil/1) |> Enum.flat_map(&target_steps/1)

  # The fields that the steps read, by name or getter, up to the first
  # step that is no field, such as a call on the value.
  defp target_path(_ctx, _class, []), do: []
  defp target_path(_ctx, nil, _steps), do: []

  defp target_path(ctx, class, [step | steps]) do
    name = step_property(step)

    case fields(ctx, class)[name] do
      nil -> []
      field -> [name | target_path(ctx, ctx.java.types[Java.element_type(field)], steps)]
    end
  end

  defp step_property(%Node{kind: :property, value: name}), do: name

  defp step_property(%Node{kind: :method, value: name, children: []}) do
    case Regex.run(~r/\A(?:get|is)([A-Z]\w*)\z/, name) do
      [_, rest] -> decapitalize(rest)
      nil -> nil
    end
  end

  defp step_property(_node), do: nil

  ## Names and paths

  # The class a method returns, unwrapped from its containers.
  defp return_type(method) do
    a = method.attributes
    type = a["generic_returns"] || a["returns"]
    if is_binary(type), do: unwrap(type, 0)
  end

  defp unwrap(_type, depth) when depth > 3, do: nil

  defp unwrap(type, depth) do
    case Regex.run(~r/\A([\w.$]+)<(.*)>\z/, String.trim(type)) do
      [_, outer, inner] ->
        if outer in @containers and not String.contains?(inner, ","),
          do: unwrap(inner, depth + 1),
          else: nil

      _ ->
        if type =~ ~r/\A[\w.$]+\z/, do: type
    end
  end

  defp interface?(class), do: class.attributes["kind"] == "interface"

  defp property(method) do
    case Regex.run(~r/\A(get|is)([A-Z]\w*)\(\)/, Java.signature(method)) do
      [_, _, rest] -> decapitalize(rest)
      _ -> nil
    end
  end

  defp fields(ctx, class), do: Java.fields(ctx.java, class)

  defp field?(ctx, class, name), do: Map.has_key?(fields(ctx, class), name)

  # The path of entity fields for a property: the field itself, else a
  # field whose name starts it, followed by the rest in that field's class.
  defp path(_ctx, _class, _prop, depth) when depth >= @max_depth, do: nil

  defp path(ctx, class, prop, depth) do
    fields = fields(ctx, class)

    case fields[prop] do
      %{} ->
        [prop]

      nil ->
        fields
        |> Enum.filter(fn {name, _} -> starts_property?(prop, name) end)
        |> Enum.sort_by(fn {name, _} -> {-byte_size(name), name} end)
        |> Enum.find_value(&prefix_path(ctx, &1, prop, depth))
    end
  end

  # Whether a field's name starts a property: `customer` in `customerName`.
  defp starts_property?(prop, name),
    do:
      String.starts_with?(prop, name) and byte_size(prop) > byte_size(name) and
        String.at(prop, byte_size(name)) =~ ~r/[A-Z]/

  # The path through a field whose name starts the property, or nil.
  defp prefix_path(ctx, {name, field}, prop, depth) do
    rest = binary_part(prop, byte_size(name), byte_size(prop) - byte_size(name))

    with %{} = target <- ctx.java.types[field["type"]],
         tail when tail != nil <- path(ctx, target, decapitalize(rest), depth + 1) do
      [name | tail]
    else
      _ -> nil
    end
  end

  defp simple(name), do: name |> String.split([".", "$"]) |> List.last()

  defp decapitalize(<<c::utf8, rest::binary>>), do: String.downcase(<<c::utf8>>) <> rest
  defp decapitalize(""), do: ""
end
