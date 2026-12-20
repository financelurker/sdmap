# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Inference do
  @moduledoc """
  An estimate about elements of the map, as defined in the specification's
  data model ("Inferences"): kept apart from the facts, with the `value`
  the `method` gave it (an integer from 0 to 100, hundredths of 1) and the
  `model` it used.

  `new/6` sorts the elements and derives the id from kind, elements and
  method (`SdmapSpec.Id.inference_id/3`).
  """

  @enforce_keys [:id, :kind, :elements, :value, :method, :model]
  defstruct [:id, :kind, :elements, :value, :method, :model, attributes: %{}]

  @typedoc "`similar` or `match` (two elements), or `family` (two or more)."
  @type kind :: String.t()

  @type t :: %__MODULE__{
          id: SdmapSpec.Id.t(),
          kind: kind(),
          elements: [SdmapSpec.Id.t()],
          value: 0..100,
          method: String.t(),
          model: String.t(),
          attributes: map()
        }

  @doc """
  Creates an estimate.

      iex> a = String.duplicate("a", 64)
      iex> b = String.duplicate("b", 64)
      iex> i = SdmapSdk.Inference.new("similar", [b, a], 83, "schema_matching", "rules 1")
      iex> {i.elements == [a, b], i.value}
      {true, 83}
  """
  @spec new(kind(), [SdmapSpec.Id.t()], 0..100, String.t(), String.t(), map()) :: t()
  def new(kind, elements, value, method, model, attributes \\ %{})
      when is_integer(value) and value in 0..100 do
    elements = Enum.sort(elements)

    %__MODULE__{
      id: SdmapSpec.Id.inference_id(kind, elements, method),
      kind: kind,
      elements: elements,
      value: value,
      method: method,
      model: model,
      attributes: attributes
    }
  end

  @doc "The estimate as a JSON object of the specification, with string keys."
  @spec to_json(t()) :: map()
  def to_json(%__MODULE__{} = i) do
    %{
      "id" => i.id,
      "kind" => i.kind,
      "elements" => i.elements,
      "value" => i.value,
      "method" => i.method,
      "model" => i.model,
      "attributes" => i.attributes
    }
  end
end
