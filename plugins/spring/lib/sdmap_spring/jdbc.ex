# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Jdbc do
  @moduledoc """
  Spring Data JDBC: the tables that aggregates are stored in
  (`SdmapSpring.JdbcModel`), and the methods that read and write them:

    * `maps` links from the classes of each aggregate to their tables, and,
      with `collection`, from an owner to the tables of its parts, which
      hold the columns that refer to it. A table that the map does not have
      yet is created.
    * A repository's methods, inherited ones included, go by their names,
      as for JPA (`SdmapSpring.Data`). Spring Data JDBC loads, saves and
      deletes an aggregate as a whole, so these read or write the tables
      of all its parts, with the path in `via`. Counting, and finding
      something other than aggregates (a projection), read the table of
      the root.
    * A `@Query` uses the tables that its SQL names; if it returns
      aggregates, the parts in collections are loaded too, by queries of
      their own.
    * `JdbcAggregateTemplate` goes by the class or the object it is given.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapJavaFlow.Texts
  alias SdmapSdk.{Diagnostic, Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpring.{CodeValues, Data, Java, JdbcModel, Lifecycle}
  alias SdmapSql.Tables

  @query "org.springframework.data.jdbc.repository.query.Query"
  @marker "org/springframework/data/jdbc/core/JdbcAggregate"
  @templates for c <- ~w(JdbcAggregateTemplate JdbcAggregateOperations),
                 do: "org.springframework.data.jdbc.core." <> c
  @by_object ~w(save insert update delete)
  @by_class ~w(findById findAll findAllById findOne streamAll streamAllById count exists existsById
               deleteById deleteAll deleteAllById)

  @doc """
  The tables and links of Spring Data JDBC in an artifact. `types` is
  `java` with the classes of the whole map as types, `homes` the
  applications that the artifact belongs to (`SdmapSql.homes/2`), and
  `datasets` the tables known in a namespace, by address.
  """
  @spec analyze(
          Java.t(),
          Java.t(),
          [Element.t()],
          [{Element.t(), String.t()}],
          (String.t() -> %{String.t() => String.t()}),
          CodeValues.context()
        ) :: Data.result()
  def analyze(java, types, classes, homes, datasets, values) do
    repos = Data.store_repositories(java, classes, "Spring Data JDBC")
    ctx = %{java: java, model: JdbcModel.read(types), values: values}

    found =
      Enum.flat_map(repos, &repository_access(ctx, &1)) ++
        Enum.flat_map(classes, &code_access(ctx, &1))

    roots = Enum.uniq(Enum.map(repos, & &1.entity) ++ for({:root, root} <- found, do: root))
    stored = stored(ctx.model, roots)

    results =
      for {home, ns} <- homes do
        addresses = datasets.(ns)
        created = tables(ctx.model, stored, Tables.by_name(addresses), home, ns)
        addresses = Map.merge(addresses, by_address(created))
        known = Tables.by_name(addresses)

        accesses =
          for {:access, {type, method, path, attrs}} <- found,
              do: {type, method, Tables.named([known], path), attrs}

        # Those that only the SQL of a query names.
        named =
          for {_, _, {:new, address}, _} <- accesses,
              uniq: true,
              do: Tables.unknown(home, ns, address)

        ambiguous =
          for {_, method, {:several, address}, _} <- accesses,
              do: Tables.ambiguous(method, address)

        partial = for {_, method, {:partial, _} = why, _} <- accesses, do: {method, nil, why}
        open = for {:open, method} <- found, do: {method, nil, :open}

        matching =
          Tables.matching([known], for({_, _, {_, name}} <- partial, uniq: true, do: name))

        links = links(accesses, by_address(named), matching)
        known = Map.merge(known, by_address(named))

        {created ++ named, mappings(ctx, stored, known) ++ links,
         ambiguous ++ Tables.unresolved(partial ++ open)}
      end

    %{
      elements: Enum.flat_map(results, &elem(&1, 0)),
      links: Enum.flat_map(results, &elem(&1, 1)),
      enrichments: [],
      diagnostics: Enum.flat_map(results, &elem(&1, 2)) ++ deep(ctx, stored)
    }
  end

  # The classes with fields in more objects inside each other than followed.
  defp deep(ctx, stored) do
    for key <- stored,
        class = ctx.java.classes[key],
        class != nil,
        fields = for(%{deep: true, field: f} <- JdbcModel.columns(ctx.model, key), do: f),
        fields != [] do
      Diagnostic.warning(
        :limit_exceeded,
        "the columns of #{Enum.join(Enum.sort(fields), ", ")} are not known: " <>
          "too many embedded objects inside each other",
        %{"element" => class.id}
      )
    end
  end

  defp by_address(tables), do: Map.new(tables, &{&1.attributes["contract"]["address"], &1.id})

  # The classes of the aggregates that have a table, sorted.
  defp stored(model, roots) do
    for(
      root <- roots,
      JdbcModel.table(model, root) != nil,
      class <- [root | for({class, _path} <- JdbcModel.aggregate(model, root), do: class)],
      do: class
    )
    |> Enum.uniq()
    |> Enum.sort()
  end

  ## Tables

  defp tables(model, stored, known, home, ns) do
    keys =
      for class <- stored, p <- JdbcModel.parts(model, class), key <- p.keys do
        {p.class, %{"name" => key, "type" => "java.lang.Object"}}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    stored
    |> Enum.group_by(&JdbcModel.table(model, &1))
    |> Enum.sort()
    |> Enum.reject(fn {table, _} -> Tables.table(known, path(table)) != nil end)
    |> Enum.map(fn {table, classes} ->
      columns = Enum.flat_map(classes, &JdbcModel.columns(model, &1))
      named = for c <- columns, do: %{"name" => c.column, "type" => c.type}
      all = named ++ Enum.flat_map(classes, &Map.get(keys, &1, []))
      ids = Enum.uniq(for c <- columns, c.id, do: c.column)
      dataset(home, ns, table, Enum.uniq_by(all, & &1["name"]), ids)
    end)
  end

  defp dataset(home, ns, {schema, name} = table, columns, ids) do
    address = SdmapSql.Schema.key(path(table))
    sql = %{"schema" => schema, "columns" => columns, "primary_key" => ids}

    Element.new("dataset", home.source, Contract.key("sql", ns, address),
      name: name,
      parent: home.id,
      layers: ["database"],
      attributes: %{
        "contract" => Contract.attribute("data", "sql", ns, address),
        "shape" => "table",
        "sql" => Map.reject(sql, fn {_, v} -> v in [nil, []] end)
      }
    )
  end

  defp path({nil, name}), do: [name]
  defp path({schema, name}), do: [schema, name]

  defp mappings(ctx, stored, known) do
    for key <- stored, class = ctx.java.classes[key], class != nil, link <- maps(ctx, class) do
      {target, attributes} = link
      Link.new("maps", class.id, table_id(ctx.model, target, known), attributes)
    end
  end

  # The class's own table, then those of its parts; several fields may
  # have parts of the same class.
  defp maps(ctx, class) do
    own = for c <- JdbcModel.columns(ctx.model, class.key), do: field(c, c.column, class)

    parts =
      for p <- JdbcModel.parts(ctx.model, class.key), key <- p.keys do
        {p.class, field(p, key, class)}
      end

    [{class.key, %{"fields" => sorted(own)}}] ++
      for {part, fields} <- Enum.sort(Enum.group_by(parts, &elem(&1, 0), &elem(&1, 1))) do
        {part, %{"fields" => sorted(fields), "collection" => true}}
      end
  end

  defp field(member, column, class) do
    field = %{"field" => member.field, "column" => column}

    if member.declared_in == class.key,
      do: field,
      else: Map.put(field, "declared_in", member.declared_in)
  end

  defp sorted(fields), do: Enum.sort_by(fields, &{&1["field"], &1["column"]})

  defp table_id(model, class, known), do: Tables.table(known, path(JdbcModel.table(model, class)))

  # One link per kind, method and table, with all ways to reach the table.
  defp links(accesses, named, matching) do
    for {type, method, table, attrs} <- accesses,
        {id, attrs} <- ids(table, attrs, named, matching) do
      {{type, method.id, id}, attrs}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {{type, method, id}, attrs} -> Link.new(type, method, id, merge(attrs)) end)
  end

  defp ids({:new, address}, attrs, named, _matching), do: [{named[address], attrs}]
  defp ids({:several, _address}, _attrs, _named, _matching), do: []

  # Any of the tables that match a part of the name.
  defp ids({:partial, name}, attrs, _named, matching),
    do: for(id <- matching[name], do: {id, Map.put(attrs, "runs", "possible")})

  defp ids(id, attrs, _named, _matching), do: [{id, attrs}]

  defp merge(attrs) do
    vias = attrs |> Enum.flat_map(&(&1["via"] || [])) |> Enum.uniq() |> Enum.sort_by(& &1["path"])
    named? = vias != [] and Enum.any?(attrs, &(&1["via"] == nil))
    heuristic? = Enum.all?(attrs, &(&1["heuristic"] == true))

    for {key, value, true} <- [
          {"via", vias, vias != []},
          {"named", true, named?},
          {"heuristic", true, heuristic?},
          {"runs", "possible", Enum.all?(attrs, &(&1["runs"] == "possible"))}
        ],
        into: Link.join_places(%{}, attrs),
        do: {key, value}
  end

  ## Repositories

  defp repository_access(ctx, repo) do
    Enum.flat_map(repo.methods, fn method ->
      case Enum.find(Java.annotations(method), &(&1["type"] == @query)) do
        nil -> named_access(ctx, repo, method)
        query -> query_access(ctx, repo, method, Java.string(query, "value") || "")
      end
    end)
  end

  defp named_access(ctx, repo, method) do
    name = Java.method_name(method)

    case Data.kind(name) do
      nil ->
        []

      "writes" ->
        aggregate(ctx, method, repo.entity, "writes", %{})

      "reads" ->
        if loads?(ctx, repo, method),
          do: aggregate(ctx, method, repo.entity, "reads", %{}),
          else: root(ctx, method, repo.entity, "reads", %{})
    end
  end

  defp loads?(ctx, repo, method),
    do: Lifecycle.method_events(method, %{repo.entity => true}, ctx.java.classes) == ["load"]

  defp query_access(ctx, repo, method, sql) do
    uses = SdmapSql.uses(sql)

    loaded =
      if uses.writes == [],
        do:
          Lifecycle.query_entities(method, %{repo.entity => true}, ctx.java.classes, repo.entity),
        else: []

    named =
      for {type, paths} <- [{"reads", uses.reads}, {"writes", uses.writes}],
          path <- paths,
          do: {:access, {type, method, path, %{}}}

    for(true <- [uses.open], do: {:open, method}) ++
      named ++
      for entity <- loaded,
          {class, path} <- JdbcModel.aggregate(ctx.model, entity, & &1.collection),
          do: part(ctx, method, entity, {class, path}, "reads", %{})
  end

  # An access to all tables of an aggregate, and one to its root only.
  defp aggregate(ctx, method, entity, type, attrs) do
    root(ctx, method, entity, type, attrs) ++
      for {class, path} <- JdbcModel.aggregate(ctx.model, entity),
          do: part(ctx, method, entity, {class, path}, type, attrs)
  end

  defp root(ctx, method, entity, type, attrs) do
    case JdbcModel.table(ctx.model, entity) do
      nil -> []
      table -> [{:root, entity}, {:access, {type, method, path(table), attrs}}]
    end
  end

  defp part(ctx, method, entity, {class, path}, type, attrs) do
    via = [%{"entity" => entity, "path" => Enum.join(path, ".")}]
    table = path(JdbcModel.table(ctx.model, class))
    {:access, {type, method, table, Map.put(attrs, "via", via)}}
  end

  ## Calls in the code

  defp code_access(ctx, class) do
    objects = for t <- @templates, n <- @by_object, do: {t, n}

    with true <- class.attributes["kind"] != "interface",
         {:ok, bytes} <- ctx.values.read.(class),
         true <- :binary.match(bytes, @marker) != :nomatch,
         {:ok, parsed} <- ClassFile.parse(bytes, arguments: objects, addresses: by_class()) do
      methods = Map.new(Java.methods(ctx.java, class), &{&1.key, &1})

      for m <- parsed.methods,
          element = methods["#{class.key}##{m.name}#{m.descriptor}"],
          element != nil,
          found <- calls(ctx, CodeValues.followed(ctx.values, element, m), element),
          do: found
    else
      _ -> []
    end
  end

  defp by_class, do: for(t <- @templates, n <- @by_class, do: {t, n})

  defp calls(ctx, m, element) do
    by_constant =
      for %{call: {_, name, _}} = site <- ClassFile.call_sites(m, by_class()),
          {place, at, class} <- CodeValues.entity_classes(ctx.values, element, m, site),
          found <- template_access(ctx, place, class, name),
          do: at(found, at)

    by_constant ++
      for %{call: {_, _, "(Ljava/lang/Object;" <> _}} = argument <- m.arguments,
          {objects, _all?} =
            CodeValues.objects(ctx.values, element, argument, &JdbcModel.table(ctx.model, &1)),
          o <- objects,
          attrs = if(o.sure, do: %{}, else: %{"heuristic" => true}),
          found <- aggregate(ctx, o.method, o.class, "writes", attrs),
          do: at(found, {o.line, o.node})
  end

  # An access with the place of the call that makes it, if the control
  # flow of the method has it.
  defp at({:access, {type, method, path, attrs}}, place),
    do: {:access, {type, method, path, Texts.put_places(attrs, [place], method)}}

  defp at(found, _place), do: found

  defp template_access(ctx, element, class, "delete" <> _),
    do: aggregate(ctx, element, class, "writes", %{})

  defp template_access(ctx, element, class, name) do
    if String.starts_with?(name, ["count", "exists"]),
      do: root(ctx, element, class, "reads", %{}),
      else: aggregate(ctx, element, class, "reads", %{})
  end
end
