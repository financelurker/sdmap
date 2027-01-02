# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Across do
  @moduledoc """
  Where a flow goes on in the maps of other applications: the contracts
  that meet across maps, by the specification's "Contracts across maps".

  `contracts/2` takes from one map the contracts that its code leaves
  through (role `out`) and is reached through (role `in`), of the
  concepts `call` and `message`. `SdmapCore.QueryStore` keeps them with
  each map, so that pairing several maps reads only these.

  `pairs/1` pairs the contracts of several maps. A contract that a map
  offers counts under its own namespace and under each name of the map's
  `services` for its technology. Then, between different maps, from a
  contract with role `out` to one with role `in`:

    * the same contract id, both with a namespace: for certain, `basis`
      `id` (its own namespace) or `service` (a name of `services`);
    * joined by `SdmapCore.Matches`, both with a namespace: possibly, with
      the `basis` of the `matches` link;
    * the same, or by `SdmapCore.Matches` overlapping, address and
      technology when one side has no namespace: possibly, `basis`
      `namespace`.

  Each pair is found once, with the strongest of its reasons. Grouping by
  contract id and `SdmapCore.Matches` keep this near-linear in the number
  of contracts of all maps.

  What meets across maps depends on which maps there are, so it is not
  part of any map: `write/3` and `read/2` keep it in a file of its own,
  under a key of the maps it was found in.
  """

  alias SdmapCore.Matches
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.{Contract, Id}

  @format 3

  @concepts ["call", "message"]

  @typedoc """
  A contract of one map that code leaves through (`:out`) or is reached
  through (`:in`): the element's id and name, the contract and the
  element's attributes, which patterns read.
  """
  @type contract :: %{
          id: String.t(),
          name: String.t(),
          side: :in | :out,
          concept: String.t(),
          technology: String.t(),
          namespace: String.t() | nil,
          address: String.t(),
          attributes: map()
        }

  @typedoc "An element of a map: the map's name and the element's id."
  @type place :: {String.t(), String.t()}

  @typedoc """
  Where a contract that code leaves through goes on in another map: that
  map, the contract element there with its name and technology, whether
  they meet for certain, and why; and the name of the contract it leaves
  through (`from_name`).
  """
  @type onward :: %{
          map: String.t(),
          id: String.t(),
          name: String.t(),
          technology: String.t(),
          certain: boolean(),
          basis: String.t(),
          from_name: String.t()
        }

  @typedoc "The contracts of each map that meet contracts of others, by place."
  @type pairs :: %{place() => [onward()]}

  @typedoc """
  Where a contract that a map offers is met from other maps: that map, the
  contract element there that code leaves through, with its name and
  technology, whether they meet for certain, and why.
  """
  @type met :: %{
          map: String.t(),
          id: String.t(),
          name: String.t(),
          technology: String.t(),
          certain: boolean(),
          basis: String.t()
        }

  @typedoc "The contracts of each map that others meet, by place: `pairs` the other way."
  @type back :: %{place() => [met()]}

  @doc """
  The contracts among `elements` that code of the map leaves through or is
  reached through, as `links` tell, sorted by id and side.
  """
  @spec contracts([Element.t()], [Link.t()]) :: [contract()]
  def contracts(elements, links) do
    realizations = Contract.realization_links()

    sides =
      for %Link{type: type, to: to} <- links,
          {concept, side} <- [realizations[type]],
          concept in @concepts,
          into: MapSet.new(),
          do: {to, side}

    for %Element{id: id, name: name, type: type, attributes: attributes} <- elements,
        concept = Contract.concept(type),
        concept in @concepts,
        %{"technology" => technology, "address" => address} = c <- [attributes["contract"]],
        is_binary(address),
        side <- [:in, :out],
        MapSet.member?(sides, {id, side}) do
      %{
        id: id,
        name: name,
        side: side,
        concept: concept,
        technology: technology,
        namespace: c["namespace"],
        address: address,
        attributes: attributes
      }
    end
  end

  @doc """
  The contracts that meet across `maps`, each given as its name, its
  `services` and its `contracts/2`. Keyed by the place of each contract
  with role `out` that meets any, each list sorted by map and id. The
  result does not depend on the order of `maps`.
  """
  @spec pairs([{String.t(), %{String.t() => [String.t()]}, [contract()]}]) :: pairs()
  def pairs(maps) do
    entries =
      for {map, services, contracts} <- maps,
          c <- contracts,
          do: Map.merge(c, %{map: map, names: names(c, services)})

    offered = for e <- entries, e.side == :in, into: %{}, do: {{e.map, e.id}, e}
    leaving = for e <- entries, e.side == :out, into: %{}, do: {{e.map, e.id}, e.name}

    (named(entries) ++ unnamed(entries))
    |> Enum.group_by(fn {from, to, _certain, _basis} -> {from, to} end)
    |> Enum.map(fn {{from, {map, id} = to}, found} ->
      {_, _, certain, basis} = Enum.min_by(found, fn {_, _, c, b} -> {not c, rank(b)} end)
      %{name: name, technology: technology} = offered[to]

      {from,
       %{
         map: map,
         id: id,
         name: name,
         technology: technology,
         certain: certain,
         basis: basis,
         from_name: leaving[from]
       }}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {from, onward} -> {from, Enum.sort_by(onward, &{&1.map, &1.id})} end)
  end

  @doc """
  `pairs` the other way: for each contract that a map offers and others
  meet, where they leave from, each list sorted by map and id. Linear in
  the number of pairs.
  """
  @spec back(pairs()) :: back()
  def back(pairs) do
    for {{map, id}, onward} <- pairs, o <- onward do
      {{o.map, o.id},
       %{
         map: map,
         id: id,
         name: o.from_name,
         technology: o.technology,
         certain: o.certain,
         basis: o.basis
       }}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {place, met} -> {place, Enum.sort_by(met, &{&1.map, &1.id})} end)
  end

  # The namespaces a contract counts under across maps: those of a contract
  # that the map offers include the names of its services.
  defp names(%{side: :out, namespace: ns}, _services), do: List.wrap(ns)

  defp names(%{side: :in, namespace: ns, technology: technology}, services),
    do: Enum.uniq(List.wrap(ns) ++ Map.get(services, technology, []))

  # Both sides named: under each name of the offering side.
  defp named(entries) do
    variants =
      for e <- entries, e.names != [], name <- e.names do
        basis = if name == e.namespace, do: "id", else: "service"
        Map.merge(e, %{namespace: name, basis: basis})
      end

    found(variants, fn _out, inn -> {true, inn.basis} end)
  end

  # One side without a name: by address alone, only possibly. Each side
  # without a name is compared with every other, not two named ones, so
  # that the work grows with what is found.
  defp unnamed(entries) do
    variants = for e <- entries, do: Map.merge(e, %{namespace: nil, basis: "namespace"})
    {nameless, named} = Enum.split_with(variants, &(&1.names == []))
    possibly = fn _out, _in -> {false, "namespace"} end

    {nameless_outs, nameless_ins} = Enum.split_with(nameless, &(&1.side == :out))
    named_outs = Enum.filter(named, &(&1.side == :out))
    ins = Enum.filter(variants, &(&1.side == :in))

    found(nameless_outs ++ ins, possibly) ++ found(named_outs ++ nameless_ins, possibly)
  end

  # The pairs of `variants` from role `out` to role `in` in different maps:
  # with the same contract id as `same.(out, in)` says, and those that
  # `SdmapCore.Matches` joins, possibly, unless `same` gives `nil`.
  defp found(variants, same) do
    numbered =
      variants |> Enum.with_index() |> Map.new(fn {v, i} -> {Integer.to_string(i), v} end)

    exact =
      numbered
      |> Map.values()
      |> Enum.group_by(&Contract.id(&1.concept, &1.technology, &1.namespace, &1.address))
      |> Enum.flat_map(fn {_id, group} ->
        {outs, ins} = Enum.split_with(group, &(&1.side == :out))

        for out <- outs,
            inn <- ins,
            out.map != inn.map,
            {certain, basis} <- [same.(out, inn)],
            do: {{out.map, out.id}, {inn.map, inn.id}, certain, basis}
      end)

    elements =
      for {n, v} <- numbered do
        contract = %{"namespace" => v.namespace, "id" => contract_id(v)}

        %Element{
          id: n,
          type: if(v.concept == "call", do: "operation", else: "channel"),
          key: n,
          name: n,
          source: v.map,
          attributes: Map.update!(v.attributes, "contract", &Map.merge(&1, contract))
        }
      end

    matched =
      for %Link{from: a, to: b, attributes: %{"basis" => basis}} <- Matches.links(elements),
          {out, inn} <- [{numbered[a], numbered[b]}, {numbered[b], numbered[a]}],
          out.side == :out and inn.side == :in and out.map != inn.map,
          {_, _} <- [same.(out, inn)],
          do: {{out.map, out.id}, {inn.map, inn.id}, false, matched_basis(out, inn, basis)}

    exact ++ matched
  end

  defp contract_id(v), do: Contract.id(v.concept, v.technology, v.namespace, v.address)

  defp matched_basis(out, inn, basis),
    do: if(out.basis == "namespace" or inn.basis == "namespace", do: "namespace", else: basis)

  defp rank(basis), do: Enum.find_index(~w(id service pattern suffix namespace), &(&1 == basis))

  @doc """
  The key of the pairs of maps, each given as its name, the key of what
  its contracts were taken from (such as its map cache key) and its
  `services`: the same maps give the same key.
  """
  @spec key([{String.t(), String.t(), %{String.t() => [String.t()]}}]) :: Id.t()
  def key(maps) do
    Id.value_id(%{
      "format" => @format,
      "maps" => for({name, key, services} <- Enum.sort(maps), do: [name, key, services])
    })
  end

  @doc """
  Writes `pairs` with their `key` to `path`, through a temporary file, and
  with them `back/1` of them, so that a question about either reads it, and the
  names of the maps of which some was not read (`unread`).
  """
  @spec write(Path.t(), Id.t(), pairs(), [String.t()]) :: :ok | {:error, File.posix()}
  def write(path, key, pairs, unread) do
    tmp = "#{path}.#{System.unique_integer([:positive])}.tmp"
    data = :erlang.term_to_binary({@format, key, pairs, back(pairs), unread}, [:deterministic])

    with :ok <- File.mkdir_p(Path.dirname(path)),
         :ok <- File.write(tmp, data),
         :ok <- File.rename(tmp, path) do
      :ok
    else
      error ->
        File.rm(tmp)
        error
    end
  end

  @doc """
  The pairs in `path`, their `back/1` and the maps not read in full, if they were found under `key`,
  else `:miss`; a file that cannot be read is a miss too.
  """
  @spec read(Path.t(), Id.t()) :: {:ok, pairs(), back(), [String.t()]} | :miss
  def read(path, key) do
    with {:ok, data} <- File.read(path),
         {@format, ^key, pairs, back, unread}
         when is_map(pairs) and is_map(back) and is_list(unread) <- safe_term(data) do
      {:ok, pairs, back, unread}
    else
      _ -> :miss
    end
  end

  defp safe_term(data) do
    :erlang.binary_to_term(data, [:safe])
  rescue
    ArgumentError -> nil
  end
end
