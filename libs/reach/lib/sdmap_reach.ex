# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach do
  @moduledoc """
  Where a chain goes on from a contract, as steps 3 and 5 of the
  specification's "Following a chain" say, for every reader of a map: the
  core's query (through its index and its scan) and the outputs that
  follow a call to the code that handles it (`offerers/2`).

    * From a contract, to the contracts of the same contract id and those
      that a `matches` link joins with one of them, of the same concept.
      Their realization links with role `in` lead to the code.
    * A `configuration` contract ends the chain.
    * A `data` contract ends the chain too, unless a `trigger` stands for
      data arriving there: a trigger of the same technology, namespace and
      address, or one that a `matches` link joins with it. Then the chain
      goes on to those triggers (and to the code that handles them)
      instead.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  @offer_links ~w(exposes listens handles)

  @typedoc """
  How the map is read: `same` gives the contracts of a contract id,
  `matched` the contracts that a `matches` link joins with a contract, and
  `offers` (needed by `offerers/2` only) the links to a contract with the
  element each comes from (`nil` if it is not in the map).
  """
  @type access :: %{
          required(:same) => (String.t() -> [Element.t()]),
          required(:matched) => (Element.t() -> [Element.t()]),
          optional(:offers) => (Element.t() -> [{Link.t(), Element.t() | nil}])
        }

  @doc """
  Whether the chain ends at `contract`, and the contracts whose code it
  goes on to (for an ending contract: those of a chain that starts there),
  sorted by id, without repeats.
  """
  @spec from(Element.t(), access()) :: {boolean(), [Element.t()]}
  def from(%Element{} = contract, access) do
    concept = Contract.concept(contract.type)
    group = with_self(access.same.(contract_id(contract)), contract)
    joined = group |> Enum.flat_map(access.matched) |> Enum.flat_map(&same_of(&1, access))
    base = sorted(group ++ Enum.filter(joined, &(Contract.concept(&1.type) == concept)))

    case concept do
      "configuration" ->
        {true, base}

      "data" ->
        case sorted(triggers(contract, access) ++ of_concept(joined, "trigger")) do
          [] -> {true, base}
          triggers -> {false, triggers}
        end

      _ ->
        {false, base}
    end
  end

  @doc """
  The contracts from which a chain goes on to `contract`, the reverse of
  `from/2`: those of the same contract id and those a `matches` link joins
  with one of them, of the same concept, and for a `trigger`, the data
  contracts it stands for data arriving at. Sorted by id, without repeats.
  """
  @spec to(Element.t(), access()) :: [Element.t()]
  def to(%Element{} = contract, access) do
    concept = Contract.concept(contract.type)
    group = with_self(access.same.(contract_id(contract)), contract)
    joined = group |> Enum.flat_map(access.matched) |> Enum.flat_map(&same_of(&1, access))
    base = group ++ Enum.filter(joined, &(Contract.concept(&1.type) == concept))

    case concept do
      "trigger" -> sorted(base ++ data(contract, access) ++ of_concept(joined, "data"))
      _ -> sorted(base)
    end
  end

  @doc """
  The code that offers `contract`, where a chain goes on to (`from/2`):
  the elements other than contracts with an `exposes`, `listens` or
  `handles` link to one of those contracts, each once, with that link and
  whether it is only possible (its contract has another contract id, joined
  by a `matches` link). Sorted by possible, link type, key and id.
  """
  @spec offerers(Element.t(), access()) :: [{Link.t(), Element.t(), boolean()}]
  def offerers(%Element{} = contract, access) do
    {_ends, contracts} = from(contract, access)
    own = contract_id(contract)

    for c <- contracts,
        {l, m} <- access.offers.(c),
        l.type in @offer_links,
        m != nil and Contract.concept(m.type) == nil do
      {l, m, contract_id(c) != own}
    end
    |> Enum.sort_by(fn {l, m, possible} -> {possible, l.type, m.key, m.id} end)
    |> Enum.uniq_by(fn {_, m, _} -> m.id end)
  end

  @doc """
  The access for a map given as lists of elements and links, for readers
  without an index of their own.
  """
  @spec access([Element.t()], [Link.t()]) :: access()
  def access(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})

    same =
      elements
      |> Enum.filter(&(Contract.concept(&1.type) != nil))
      |> Enum.group_by(&contract_id/1)
      |> Map.new(fn {id, list} -> {id, Enum.sort_by(list, & &1.id)} end)

    matched =
      for l <- links,
          l.type == "matches",
          {a, b} <- [{l.from, l.to}, {l.to, l.from}],
          other = by_id[b],
          other != nil,
          reduce: %{} do
        acc -> Map.update(acc, a, [other], &[other | &1])
      end

    offers =
      for l <- links, l.type in @offer_links, reduce: %{} do
        acc -> Map.update(acc, l.to, [{l, by_id[l.from]}], &[{l, by_id[l.from]} | &1])
      end

    %{
      same: &Map.get(same, &1, []),
      matched: &(matched |> Map.get(&1.id, []) |> Enum.sort_by(fn e -> e.id end)),
      offers: &Map.get(offers, &1.id, [])
    }
  end

  @doc "Whether the chain ends at `contract`; see `from/2`."
  @spec ends?(Element.t(), access()) :: boolean()
  def ends?(contract, access), do: contract |> from(access) |> elem(0)

  @doc "The contract id of a contract element (its id if it has none)."
  @spec contract_id(Element.t()) :: String.t()
  def contract_id(element), do: get_in(element.attributes, ["contract", "id"]) || element.id

  @doc """
  The operation, as its technology and address, that a call of the method
  `key` (its element `callee`, if the map has it) from `caller` makes, or
  `nil`: a stub method (`role: "stub"` in the attribute of a technology,
  such as `grpc`), or a method of the `stub` class of one of the caller's
  `requests` in such an attribute, named after the operation (`getQuote`
  for `pkg.Pricing/GetQuote`).
  """
  @spec stub_address(Element.t(), String.t(), Element.t() | nil) :: {String.t(), String.t()} | nil
  def stub_address(caller, key, callee),
    do: stub_role(callee) || stub_request(caller, key)

  defp stub_role(nil), do: nil

  defp stub_role(%Element{attributes: attributes}) do
    Enum.find_value(Enum.sort(attributes), fn
      {technology, %{"role" => "stub", "address" => address}} -> {technology, address}
      _ -> nil
    end)
  end

  defp stub_request(caller, key) do
    [class | rest] = String.split(key, "#", parts: 2)
    name = rest |> List.first("") |> String.split("(", parts: 2) |> hd()

    caller.attributes
    |> Enum.sort()
    |> Enum.flat_map(fn
      {technology, %{"requests" => [_ | _] = requests}} ->
        Enum.map(requests, &{technology, &1["stub"], &1["address"]})

      _ ->
        []
    end)
    |> Enum.find_value(fn {technology, stub, address} ->
      if stub == class and is_binary(address) and rpc_name(address) == name,
        do: {technology, address}
    end)
  end

  defp rpc_name(address) do
    case address |> String.split("/") |> List.last() do
      <<first::utf8, rest::binary>> -> String.downcase(<<first::utf8>>) <> rest
      other -> other
    end
  end

  # The triggers of the same technology, namespace and address.
  defp triggers(contract, access) do
    case Map.get(contract.attributes, "contract") do
      %{"technology" => technology, "address" => address} = c
      when is_binary(technology) and is_binary(address) ->
        access.same.(Contract.id("trigger", technology, c["namespace"], address))

      _ ->
        []
    end
  end

  # The data contracts of the same technology, namespace and address.
  defp data(contract, access) do
    case Map.get(contract.attributes, "contract") do
      %{"technology" => technology, "address" => address} = c
      when is_binary(technology) and is_binary(address) ->
        access.same.(Contract.id("data", technology, c["namespace"], address))

      _ ->
        []
    end
  end

  defp same_of(element, access), do: with_self(access.same.(contract_id(element)), element)

  defp with_self(list, element),
    do: if(Enum.any?(list, &(&1.id == element.id)), do: list, else: [element | list])

  defp of_concept(elements, concept),
    do: Enum.filter(elements, &(Contract.concept(&1.type) == concept))

  defp sorted(elements), do: elements |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)
end
