# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSql.Schema do
  @moduledoc """
  The state of a database schema after a sequence of statements
  (`SdmapSql.statements/1`), such as the migrations of a project applied in
  their order.

  Tables and routines are known by their **key**: the name as written,
  qualified by its schema if one is named, in lower case (`shop.orders`,
  `orders`). SQL identifiers are treated as case-insensitive, quoted or
  not; a table named once with and once without its schema counts as two.

  A statement about a table or routine that is not known (such as an
  `ALTER TABLE` of a table created elsewhere) is ignored. Each table and
  routine records the files that created and changed it, in order.
  """

  @typedoc "A table and the files that created and changed it."
  @type table :: %{
          name: String.t(),
          schema: String.t() | nil,
          columns: [%{name: String.t(), type: String.t()}],
          primary_key: [String.t()],
          references: [String.t()],
          files: [String.t()]
        }

  @typedoc "A routine and the files that created it."
  @type routine :: %{
          name: String.t(),
          schema: String.t() | nil,
          kind: :function | :procedure,
          reads: [String.t()],
          writes: [String.t()],
          files: [String.t()]
        }

  @typedoc "Tables and routines by key."
  @type t :: %{tables: %{String.t() => table()}, routines: %{String.t() => routine()}}

  @doc "An empty schema."
  @spec new() :: t()
  def new, do: %{tables: %{}, routines: %{}}

  @doc ~S"""
  The key of a name: its parts joined with dots, in lower case.

      iex> SdmapSql.Schema.key(["Shop", "Orders"])
      "shop.orders"
  """
  @spec key([String.t()]) :: String.t()
  def key(path), do: path |> Enum.join(".") |> String.downcase()

  @doc """
  Applies the statements of one file, in order. The tables a routine
  reads and writes are keys.
  """
  @spec apply(t(), [SdmapSql.statement()], String.t()) :: t()
  def apply(schema, statements, file), do: Enum.reduce(statements, schema, &step(&1, &2, file))

  @doc "The tables, sorted by key: `{key, table}`."
  @spec tables(t()) :: [{String.t(), table()}]
  def tables(schema), do: Enum.sort(schema.tables)

  @doc "The routines, sorted by key: `{key, routine}`."
  @spec routines(t()) :: [{String.t(), routine()}]
  def routines(schema), do: Enum.sort(schema.routines)

  defp step({:create_table, t}, schema, file) do
    key = key(List.wrap(t.schema) ++ [t.name])
    put_in(schema, [:tables, key], Map.put(t, :files, [file]))
  end

  defp step({:alter_table, path, changes}, schema, file) do
    key = key(path)

    case schema.tables do
      %{^key => table} ->
        {key, table} = Enum.reduce(changes, {key, table}, &alter/2)
        table = %{table | files: Enum.uniq(table.files ++ [file])}
        %{schema | tables: schema.tables |> Map.delete(key(path)) |> Map.put(key, table)}

      _ ->
        schema
    end
  end

  defp step({:drop_table, paths}, schema, _file),
    do: %{schema | tables: Map.drop(schema.tables, Enum.map(paths, &key/1))}

  defp step({:create_routine, r}, schema, file) do
    routine = %{
      r
      | reads: r.reads |> Enum.map(&key/1) |> Enum.uniq() |> Enum.sort(),
        writes: r.writes |> Enum.map(&key/1) |> Enum.uniq() |> Enum.sort()
    }

    put_in(
      schema,
      [:routines, key(List.wrap(r.schema) ++ [r.name])],
      Map.put(routine, :files, [file])
    )
  end

  defp step({:drop_routine, path}, schema, _file),
    do: %{schema | routines: Map.delete(schema.routines, key(path))}

  defp alter({:add_column, column}, {key, table}) do
    if Enum.any?(table.columns, &same?(&1.name, column.name)),
      do: {key, table},
      else: {key, %{table | columns: table.columns ++ [column]}}
  end

  defp alter({:drop_column, name}, {key, table}) do
    {key,
     %{
       table
       | columns: Enum.reject(table.columns, &same?(&1.name, name)),
         primary_key: Enum.reject(table.primary_key, &same?(&1, name))
     }}
  end

  defp alter({:rename_column, old, new}, {key, table}) do
    rename = fn name -> if same?(name, old), do: new, else: name end

    {key,
     %{
       table
       | columns: Enum.map(table.columns, &%{&1 | name: rename.(&1.name)}),
         primary_key: Enum.map(table.primary_key, rename)
     }}
  end

  defp alter({:rename_table, new}, {_key, table}),
    do: {key(List.wrap(table.schema) ++ [new]), %{table | name: new}}

  defp same?(a, b), do: String.downcase(a) == String.downcase(b)
end
