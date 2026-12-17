# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.Query.Reach do
  @moduledoc """
  Where a chain goes on from a contract, as steps 3 and 5 of the
  specification's "Following a chain" say, for every way the query reads a
  map (`SdmCore.Query.Index`, `SdmCore.Query.Scan` and through them
  `SdmCore.Query.Abstract`).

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

  alias SdmSdk.Element
  alias SdmSpec.Contract

  @typedoc """
  How the map is read: `same` gives the contracts of a contract id,
  `matched` the contracts that a `matches` link joins with a contract.
  """
  @type access :: %{
          same: (String.t() -> [Element.t()]),
          matched: (Element.t() -> [Element.t()])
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

  @doc "Whether the chain ends at `contract`; see `from/2`."
  @spec ends?(Element.t(), access()) :: boolean()
  def ends?(contract, access), do: contract |> from(access) |> elem(0)

  @doc "The contract id of a contract element (its id if it has none)."
  @spec contract_id(Element.t()) :: String.t()
  def contract_id(element), do: get_in(element.attributes, ["contract", "id"]) || element.id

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
