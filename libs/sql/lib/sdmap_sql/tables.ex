# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSql.Tables do
  @moduledoc """
  Finds the tables of the map that the names in SQL stand for.

  A name stands for the table at its address, or for the only one whose
  address ends with it. A name of several tables is not clear
  (`ambiguous/2`), and one that nothing in the map defines is a table that
  only SQL knows (`unknown/3`).
  """

  alias SdmapSdk.{Diagnostic, Element, Link}
  alias SdmapSpec.{Contract, PatternPairs}

  @typedoc """
  Tables by name: the id of the one at an address, or of the only one whose
  address ends with the name (`orders` of `shop.orders`), or `:several`.
  """
  @type names :: %{String.t() => String.t() | :several}

  @doc """
  The tables (`"dataset"`) or routines (`"operation"`) of a namespace among
  the elements, as ids by address.
  """
  @spec contracts([Element.t()], String.t(), String.t()) :: %{String.t() => String.t()}
  def contracts(elements, type, ns) do
    for e <- elements,
        e.type == type,
        %{"technology" => "sql", "namespace" => ^ns, "address" => address} <- [
          e.attributes["contract"]
        ],
        into: %{},
        do: {address, e.id}
  end

  @doc """
  The tables of any namespace that map entities whose methods an artifact
  calls (`own`: its elements by id), by name: a module of entities that it
  does not bundle. `sources` are those of further entities that it uses.
  """
  @spec of_used_entities([Element.t()], [Link.t()], map(), Enumerable.t(String.t())) :: names()
  def of_used_entities(elements, links, own, sources) do
    entities = for %Link{type: "maps", from: class} <- links, into: MapSet.new(), do: class

    used =
      for %Link{type: "calls", from: from, to: to} <- links,
          is_map_key(own, from),
          not is_map_key(own, to),
          into: MapSet.new(),
          do: to

    # A method is of the source that its class is of.
    sources =
      for %Element{type: "function", id: id, parent: class, source: source} <- elements,
          id in used,
          class in entities,
          into: MapSet.new(sources),
          do: source

    for %Element{type: "dataset", source: source} = e <- elements,
        source in sources,
        %{"technology" => "sql", "address" => address} <- [e.attributes["contract"]] do
      {address, e.id}
    end
    |> by_name()
  end

  @doc "The ids of tables by address, to be found by name."
  @spec by_name(Enumerable.t({String.t(), String.t()})) :: names()
  def by_name(tables) do
    ends =
      for {address, id} <- tables, name <- address |> String.split(".") |> ends(), do: {name, id}

    Map.merge(only(ends), only(tables))
  end

  defp only(named) do
    for {name, id} <- named, reduce: %{} do
      acc -> Map.update(acc, name, id, &if(&1 == id, do: id, else: :several))
    end
  end

  defp ends([_ | [_ | _] = rest]), do: [Enum.join(rest, ".") | ends(rest)]
  defp ends(_parts), do: []

  @doc "The table of a name as written (its parts), or nil if it is unknown or not clear."
  @spec table(names(), SdmapSql.path()) :: String.t() | nil
  def table(names, path) do
    case names[SdmapSql.Schema.key(path)] do
      :several -> nil
      id -> id
    end
  end

  @doc """
  The table that a name of `SdmapSql.uses/1` stands for: a known one of the
  first `names` that have it, `{:several, address}`, or, if nothing in the map
  defines it, `{:new, address}`. `{:partial, name}` if the text tells only a part
  of the name (`matching/2`): `orders{}` is the table `orders` if there is one.
  """
  @spec named([names()], SdmapSql.path()) ::
          String.t() | {:several | :new | :partial, String.t()}
  def named(names, path) do
    address = SdmapSql.Schema.key(path)

    case Enum.find_value(names, & &1[String.replace_suffix(address, "{}", "")]) do
      :several -> {:several, address}
      nil -> if address =~ "{}", do: {:partial, address}, else: {:new, address}
      id -> id
    end
  end

  # More tables than this say nothing of the one that is meant.
  @max_matching 20

  @doc """
  What each of the `partial` names may stand for: the tables of the first of
  `names` with such ones, at most #{@max_matching}, else none.

      iex> names = [%{"int_lock" => "a", "int_group" => "b", "shop.item" => "c"}]
      iex> SdmapSql.Tables.matching(names, ["{}lock", "int_{}", "{}item"])
      %{"int_{}" => ["a", "b"], "{}item" => [], "{}lock" => ["a"]}
  """
  @spec matching([%{String.t() => String.t() | [String.t()] | :several}], [String.t()]) ::
          %{String.t() => [String.t()]}
  def matching(names, partial) do
    Enum.reduce(names, Map.new(partial, &{&1, []}), fn known, found ->
      open = for {name, []} <- found, do: name
      Map.merge(found, matches(known, open))
    end)
  end

  defp matches(_known, []), do: %{}

  # An unknown part may be empty. A name that begins with one is looked up from
  # its end, so that the known part leads to the tables.
  defp matches(known, partial) do
    known = Map.reject(known, &match?({_, :several}, &1))
    {ends, begins} = Enum.split_with(partial, &String.starts_with?(&1, "{}"))

    (pairs(begins, known, & &1) ++ pairs(ends, known, &String.reverse/1))
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {name, tables} ->
      ids = tables |> Enum.flat_map(&List.wrap(known[&1])) |> Enum.uniq() |> Enum.sort()
      {name, if(length(ids) > @max_matching, do: [], else: ids)}
    end)
  end

  defp pairs([], _known, _turn), do: []

  # A schema is to a table what a folder is to a file.
  defp pairs(partial, known, turn) do
    names = Map.new(Map.keys(known), &{path(turn.(&1)), &1})
    patterns = Map.new(partial, &{&1 |> String.replace("{}", "*") |> turn.() |> path(), &1})

    for {pattern, name} <- PatternPairs.between("file", Map.keys(patterns), Map.keys(names)),
        do: {patterns[pattern], names[name]}
  end

  defp path(name), do: String.replace(name, ".", "/")

  @unresolved %{
    prepared: "the SQL of the statement is not known, because it is prepared elsewhere",
    routine: "a CallableStatement calls a routine, whose tables are not followed",
    open: "the SQL, or the table in it, is known only at run time"
  }

  @doc """
  The warnings `unresolved_sql` for statements whose tables are not all known:
  `{method, line, why}`, one for each table of `named/2` that is known in part,
  and one for what else is not known at a line of a method.
  """
  @spec unresolved([{Element.t(), pos_integer() | nil, why}]) :: [Diagnostic.t()]
        when why: :prepared | :routine | :open | {:partial, String.t()}
  def unresolved(found) do
    found
    |> Enum.sort_by(fn {method, line, why} -> {method.key, line || 0, why} end)
    |> Enum.uniq_by(fn {method, line, why} -> {method.id, line, if(is_tuple(why), do: why)} end)
    |> Enum.map(fn {method, line, why} ->
      at = if line, do: " (line #{line})", else: ""
      location = %{"source" => method.source, "item" => "artifact", "element" => method.id}
      Diagnostic.warning(:unresolved_sql, "#{method.key}#{at}: #{why(why)}", location)
    end)
  end

  defp why({:partial, name}), do: "the table `#{name}` is known only in part"
  defp why(why), do: @unresolved[why]

  @doc "The warning for an access of `method` to a name that is not clear."
  @spec ambiguous(Element.t(), String.t()) :: Diagnostic.t()
  def ambiguous(method, address) do
    Diagnostic.warning(
      :ambiguous_table,
      "#{method.key}: several schemas have a table #{address}; the access is left out",
      %{"source" => method.source, "element" => method.id}
    )
  end

  @doc "A table that nothing in the map defines, only SQL names."
  @spec unknown(Element.t(), String.t(), String.t()) :: Element.t()
  def unknown(home, ns, address) do
    {schema, name} = split(address)

    Element.new("dataset", home.source, Contract.key("sql", ns, address),
      name: name,
      parent: home.id,
      layers: ["database"],
      attributes:
        %{
          "contract" => Contract.attribute("data", "sql", ns, address),
          "known_from" => "sql",
          "shape" => "table"
        }
        |> Map.merge(if(schema, do: %{"sql" => %{"schema" => schema}}, else: %{}))
    )
  end

  @doc """
  The schema (or `nil`) and the name of an address.

      iex> SdmapSql.Tables.split("shop.orders")
      {"shop", "orders"}

      iex> SdmapSql.Tables.split("orders")
      {nil, "orders"}
  """
  @spec split(String.t()) :: {String.t() | nil, String.t()}
  def split(address) do
    case address |> String.split(".") |> Enum.split(-1) do
      {[], [name]} -> {nil, name}
      {schema, [name]} -> {Enum.join(schema, "."), name}
    end
  end
end
