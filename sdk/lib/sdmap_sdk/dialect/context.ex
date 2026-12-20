# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.Context do
  @moduledoc """
  What a dialect may read besides its document: what earlier analyzers
  found, read-only, and its own options.

    * `elements`, `links`: the elements and links of the map so far, in
      map order, as the base analyzer got them
    * `by_id`: the same elements by id
    * `options`: the dialect's options from the configuration

  Use `new/3` to build it, so that `by_id` matches `elements`.
  """

  @enforce_keys [:elements, :links, :by_id]
  defstruct [:elements, :links, :by_id, options: %{}]

  @type t :: %__MODULE__{
          elements: [SdmapSdk.Element.t()],
          links: [SdmapSdk.Link.t()],
          by_id: %{SdmapSpec.Id.t() => SdmapSdk.Element.t()},
          options: map()
        }

  @doc "A context of the given elements and links, with `by_id` built from the elements."
  @spec new([SdmapSdk.Element.t()], [SdmapSdk.Link.t()], map()) :: t()
  def new(elements, links, options \\ %{}) do
    %__MODULE__{
      elements: elements,
      links: links,
      by_id: Map.new(elements, &{&1.id, &1}),
      options: options
    }
  end
end
