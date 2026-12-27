# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Link do
  @moduledoc "A link between two elements of the map, as defined in the specification's data model."

  @enforce_keys [:type, :from, :to]
  defstruct [:type, :from, :to, attributes: %{}]

  @type t :: %__MODULE__{
          type: String.t(),
          from: SdmapSpec.Id.t(),
          to: SdmapSpec.Id.t(),
          attributes: map()
        }

  @doc "Creates a link from the element `from` to the element `to`."
  @spec new(String.t(), SdmapSpec.Id.t(), SdmapSpec.Id.t(), map()) :: t()
  def new(type, from, to, attributes \\ %{}),
    do: %__MODULE__{type: type, from: from, to: to, attributes: attributes}

  @typedoc """
  Where in a method a link was found: the source line of a call and the
  number of its `call` node in the `control_flow`, each `nil` if unknown.
  """
  @type place :: {pos_integer() | nil, non_neg_integer() | nil}

  @doc """
  The attributes with the source `lines` of all `places` a link was found
  at, as far as they are known, and their `nodes` if all are known.

      iex> SdmapSdk.Link.put_places(%{}, [{12, 4}, {7, 1}, {12, 5}])
      %{"lines" => [7, 12], "nodes" => [1, 4, 5]}

      iex> SdmapSdk.Link.put_places(%{}, [{12, 4}, {7, nil}])
      %{"lines" => [7, 12]}
  """
  @spec put_places(map(), [place()]) :: map()
  def put_places(attributes, places) do
    {lines, nodes} = Enum.unzip(places)
    put_numbers(attributes, Enum.reject(lines, &is_nil/1), if(nil in nodes, do: [], else: nodes))
  end

  @doc """
  The attributes with the `lines` and `nodes` of a link that stands for all
  that `found`, the attributes of several links, do: `nodes` only if each
  of them has some, and `synchronous: false` only if each of them has it.

      iex> later = %{"lines" => [3], "nodes" => [1], "synchronous" => false}
      iex> SdmapSdk.Link.join_places(%{}, [later, later])
      %{"lines" => [3], "nodes" => [1], "synchronous" => false}
      iex> SdmapSdk.Link.join_places(%{}, [later, %{"lines" => [5], "nodes" => [2]}])
      %{"lines" => [3, 5], "nodes" => [1, 2]}
  """
  @spec join_places(map(), [map()]) :: map()
  def join_places(attributes, found) do
    nodes = if Enum.all?(found, &is_map_key(&1, "nodes")), do: found, else: []
    attributes = put_numbers(attributes, numbers(found, "lines"), numbers(nodes, "nodes"))

    if found != [] and Enum.all?(found, &(&1["synchronous"] == false)),
      do: Map.put(attributes, "synchronous", false),
      else: attributes
  end

  defp numbers(found, key), do: Enum.flat_map(found, &Map.get(&1, key, []))

  defp put_numbers(attributes, lines, nodes) do
    for {key, [_ | _] = numbers} <- [{"lines", lines}, {"nodes", nodes}],
        into: Map.drop(attributes, ["lines", "nodes"]),
        do: {key, numbers |> Enum.sort() |> Enum.dedup()}
  end

  @doc "The sort key of a link in a map: `from`, then `type`, then `to`."
  @spec sort_key(t()) :: {String.t(), String.t(), String.t()}
  def sort_key(%__MODULE__{from: from, type: type, to: to}), do: {from, type, to}

  @doc "The link as a JSON object of the specification, with string keys."
  @spec to_json(t()) :: map()
  def to_json(%__MODULE__{} = l),
    do: %{"type" => l.type, "from" => l.from, "to" => l.to, "attributes" => l.attributes}
end
