# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Element do
  @moduledoc """
  An element of the map, as defined in the specification's data model.

  Analyzers create elements with `new/4`, which derives the id from type,
  source and key. SDM sets the visibility to the level of the element's
  source. An analyzer may set a level of its own, for example one taken over
  from a referenced map; SDM then keeps the more restrictive of the two, and
  treats a level the configuration does not know as its most restrictive
  level. Most analyzers leave it `nil`.
  """

  alias SdmSpec.Id

  @enforce_keys [:id, :type, :key, :name, :source]
  defstruct [
    :id,
    :type,
    :key,
    :name,
    :source,
    parent: nil,
    layers: [],
    visibility: nil,
    attributes: %{}
  ]

  @type t :: %__MODULE__{
          id: Id.t(),
          type: String.t(),
          key: String.t(),
          name: String.t(),
          source: String.t(),
          parent: Id.t() | nil,
          layers: [String.t()],
          visibility: String.t() | nil,
          attributes: map()
        }

  @doc """
  Creates an element. Options: `:name` (defaults to the key), `:parent` (an
  element id), `:layers` and `:attributes`. Layers are sorted and
  deduplicated.
  """
  @spec new(String.t(), String.t(), String.t(), keyword()) :: t()
  def new(type, source, key, opts \\ []) do
    %__MODULE__{
      id: Id.element_id(type, source, key),
      type: type,
      key: key,
      name: Keyword.get(opts, :name, key),
      source: source,
      parent: Keyword.get(opts, :parent),
      layers: opts |> Keyword.get(:layers, []) |> Enum.sort() |> Enum.dedup(),
      attributes: Keyword.get(opts, :attributes, %{})
    }
  end

  @doc "The element as a JSON object of the specification, with string keys."
  @spec to_json(t()) :: map()
  def to_json(%__MODULE__{} = e) do
    %{
      "id" => e.id,
      "type" => e.type,
      "key" => e.key,
      "name" => e.name,
      "source" => e.source,
      "parent" => e.parent,
      "layers" => e.layers,
      "visibility" => e.visibility,
      "attributes" => e.attributes
    }
  end
end
