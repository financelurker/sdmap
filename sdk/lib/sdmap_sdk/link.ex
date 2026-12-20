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

  @doc "The sort key of a link in a map: `from`, then `type`, then `to`."
  @spec sort_key(t()) :: {String.t(), String.t(), String.t()}
  def sort_key(%__MODULE__{from: from, type: type, to: to}), do: {from, type, to}

  @doc "The link as a JSON object of the specification, with string keys."
  @spec to_json(t()) :: map()
  def to_json(%__MODULE__{} = l),
    do: %{"type" => l.type, "from" => l.from, "to" => l.to, "attributes" => l.attributes}
end
