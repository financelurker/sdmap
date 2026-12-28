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
  alias SdmapSpec.Contract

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
  The table that SQL with these `uses` names: a known one of the first
  `names` that have it, `{:several, address}`, or, if nothing in the map
  defines it, `{:new, address}`. `nil` if the text does not tell the whole
  name.
  """
  @spec named([names()], SdmapSql.path(), %{
          :partial => [SdmapSql.path()],
          optional(atom()) => any()
        }) ::
          String.t() | {:several | :new, String.t()} | nil
  def named(names, path, uses) do
    address = SdmapSql.Schema.key(path)

    case Enum.find_value(names, & &1[address]) do
      :several -> {:several, address}
      nil -> if path not in uses.partial, do: {:new, address}
      id -> id
    end
  end

  # Where a table stands, a part that is known only at run time: `{}`, or
  # `{0}` of `MessageFormat` and `%s` of `String.format`.
  @open ~r/\A\s*\{\}|\b(?:FROM|INTO|JOIN|UPDATE|TABLE)\s+(?:\w+\.)?["`\[]?(?:\{|%s)/i

  @doc """
  Whether the text of a statement leaves open what it does or which table it
  is about, other than a name that goes on (`partial` of `SdmapSql.uses/1`).

      iex> SdmapSql.Tables.open?("select * from {} where id = ?")
      true

      iex> SdmapSql.Tables.open?("select {} from orders")
      false
  """
  @spec open?(String.t()) :: boolean()
  def open?(sql), do: Regex.match?(@open, sql)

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
