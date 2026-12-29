# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.JdbcModel do
  @moduledoc """
  The tables that Spring Data JDBC stores classes in, by the annotations
  of `org.springframework.data.relational.core.mapping` and the default
  names:

    * A class is stored in the table of its `@Table` (`value`, `schema`),
      else of its name (`OrderLine` in `order_line`).
    * A field is a column, named by `@Column`, else by its name. The
      fields of an `@Embedded` object are columns of the same table, after
      its `prefix`.
    * A field whose type, or for a list, set or map whose element, is
      another class of the application refers to a part of the aggregate:
      it has its own table, with a column for the owner (`idColumn` of
      `@MappedCollection`, else the owner's table) and, for a list or map,
      one for the key (`keyColumn`, else the owner's table and `_key`).
      Enums, and classes that a Spring `Converter` converts, are columns,
      and so is an `AggregateReference`, which only names another
      aggregate.
    * Static, `transient` and `@Transient` fields are not stored.

  Names of a custom `NamingStrategy` are code, which is not run: the
  default names stand for them.
  """

  alias SdmapSdk.Element
  alias SdmapSpring.Java

  @mapping "org.springframework.data.relational.core.mapping."
  @data "org.springframework.data.annotation."
  @converter "org.springframework.core.convert.converter.Converter"
  @keyed ~w(java.util.List java.util.Map)
  @collections ["java.util.Set", "java.util.Collection" | @keyed]
  @max_embedding 4

  @typedoc "The classes of the map, and those that converters convert."
  @type t :: %{java: Java.t(), converted: MapSet.t(String.t())}

  @typedoc "A table: its schema, if it has one, and its name."
  @type table :: {String.t() | nil, String.t()}

  @typedoc """
  A column of a class's table, with the path of its field; `deep` if that
  stands for an object embedded deeper than #{@max_embedding} levels, whose columns
  are not known.
  """
  @type column :: %{
          field: String.t(),
          column: String.t(),
          type: String.t(),
          id: boolean(),
          deep: boolean(),
          declared_in: String.t()
        }

  @typedoc """
  A part of an aggregate: the path of the field in its owner, its class,
  whether the field is a collection, and the columns that refer to the
  owner.
  """
  @type part :: %{
          field: String.t(),
          class: String.t(),
          collection: boolean(),
          keys: [String.t()],
          declared_in: String.t()
        }

  @doc "The model of the classes that `java` knows as types."
  @spec read(Java.t()) :: t()
  def read(java) do
    converted =
      for {_name, class} <- java.types,
          interface <- class.attributes["generic_interfaces"] || [],
          {@converter, args} <- [Java.type_arguments(interface)],
          arg <- args,
          into: MapSet.new(),
          do: arg

    %{java: java, converted: converted}
  end

  @doc "The table of a class (its name), or `nil` for one that is not stored in one."
  @spec table(t(), String.t()) :: table() | nil
  def table(model, key) do
    if stored?(model, key) do
      table = annotation(model.java.types[key], "Table")
      name = table && (Java.string(table, "value") || Java.string(table, "name"))
      {table && Java.string(table, "schema"), name || default_name(simple_name(key))}
    end
  end

  @doc "The columns of a class's own table, without those that refer to its owner."
  @spec columns(t(), String.t()) :: [column()]
  def columns(model, key), do: for({:column, c} <- members(model, key), do: c)

  @doc "The parts that objects of a class own directly."
  @spec parts(t(), String.t()) :: [part()]
  def parts(model, key), do: for({:part, p} <- members(model, key), do: p)

  @doc """
  The parts of the aggregate of a class, each with its path from the root,
  by way of the root's own parts that `through?` holds for. A class that
  several fields refer to is listed for each, but what it contains only
  once, so that the result grows with the classes, not with the paths
  through them.
  """
  @spec aggregate(t(), String.t(), (part() -> boolean())) :: [{String.t(), [String.t()]}]
  def aggregate(model, root, through? \\ fn _part -> true end) do
    own = for p <- parts(model, root), through?.(p), do: {p.class, [p.field]}
    reach(model, own, MapSet.new([root]))
  end

  defp reach(_model, [], _seen), do: []

  defp reach(model, found, seen) do
    {next, seen} =
      Enum.flat_map_reduce(found, seen, fn {class, _path} = part, seen ->
        if class in seen, do: {[], seen}, else: {[part], MapSet.put(seen, class)}
      end)

    below = for {class, path} <- next, p <- parts(model, class), do: {p.class, path ++ [p.field]}
    found ++ reach(model, below, seen)
  end

  @doc ~S"""
  The default name of a table or column.

      iex> Enum.map(~w(OrderLine HTTPRequest OrderB2C myURLParser), &SdmapSpring.JdbcModel.default_name/1)
      ["order_line", "http_request", "order_b2_c", "my_url_parser"]
  """
  @spec default_name(String.t()) :: String.t()
  def default_name(name) do
    ~r/(?<!^)(?<![\p{Lu}$])(?=[\p{Lu}$])|(?<!^)(?=[\p{Lu}$]\p{Ll})/u
    |> Regex.split(name)
    |> Enum.join("_")
    |> String.downcase()
  end

  ## Fields

  defp members(model, key) do
    case table(model, key) do
      nil -> []
      {_schema, table} -> members(model, model.java.types[key], {"", ""}, table, 0)
    end
  end

  # The members of a class, named after the path and the prefix of the
  # embedded objects around it.
  defp members(model, class, {path, prefix}, table, depth) do
    for declarer <- Java.super_classes(model.java, class),
        f <- declarer.attributes["fields"] || [],
        stored_field?(f),
        member <- member(model, f, {path <> f["name"], prefix}, table, depth),
        do: put_declarer(member, declarer.key, depth)
  end

  defp put_declarer({kind, member}, key, 0), do: {kind, Map.put(member, :declared_in, key)}
  defp put_declarer(member, _key, _depth), do: member

  defp member(model, f, {path, prefix}, table, depth) do
    embedded = embedded(f)
    collection? = f["type"] in @collections
    type = if collection?, do: Java.element_type(f), else: f["type"]
    class = model.java.types[type]

    cond do
      embedded != nil and class != nil and depth < @max_embedding ->
        members(model, class, {path <> ".", prefix <> prefix(embedded)}, table, depth + 1)

      stored?(model, type) ->
        [{:part, %{field: path, class: type, collection: collection?, keys: keys(f, table)}}]

      true ->
        [{:column, f |> column(path, prefix) |> Map.put(:deep, embedded != nil and class != nil)}]
    end
  end

  defp prefix(embedded),
    do: Java.string(embedded, "prefix") || Java.string(embedded, "value") || ""

  defp column(f, path, prefix) do
    named = annotation(f, "Column")

    %{
      field: path,
      column: prefix <> ((named && Java.string(named, "value")) || default_name(f["name"])),
      type: f["type"],
      id: has?(f, @data <> "Id")
    }
  end

  defp keys(f, table) do
    mapped = annotation(f, "MappedCollection") || %{}
    id = Java.string(mapped, "idColumn") || table

    if f["type"] in @keyed,
      do: [id, Java.string(mapped, "keyColumn") || table <> "_key"],
      else: [id]
  end

  # Whether objects of the class have a table of their own.
  defp stored?(model, key) do
    case model.java.types[key] do
      %Element{attributes: %{"kind" => kind}} when kind in ["class", "record"] ->
        not MapSet.member?(model.converted, key)

      _ ->
        false
    end
  end

  defp stored_field?(f) do
    not Enum.any?(f["access"] || [], &(&1 in ["static", "transient"])) and
      not has?(f, @data <> "Transient")
  end

  defp embedded(f) do
    Enum.find(f["annotations"] || [], fn a ->
      a["type"] in for(s <- ["", "$Nullable", "$Empty"], do: @mapping <> "Embedded" <> s)
    end)
  end

  defp annotation(%Element{} = class, simple), do: find(Java.annotations(class), simple)
  defp annotation(field, simple), do: find(field["annotations"] || [], simple)

  defp find(annotations, simple), do: Enum.find(annotations, &(&1["type"] == @mapping <> simple))

  defp has?(f, type), do: Enum.any?(f["annotations"] || [], &(&1["type"] == type))

  defp simple_name(key), do: key |> String.split([".", "$"]) |> List.last()
end
