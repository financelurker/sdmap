# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Dialect.Document do
  @moduledoc """
  One document as a dialect gets it from its base analyzer.

    * `language`: the language of the document, such as `html`
    * `source`, `item`: the snapshot source and item key it was read from
    * `path`: its path in the artifact, such as
      `BOOT-INF/classes/templates/owners/ownerDetails.html`, or `nil`
    * `artifact`: the element of the artifact it belongs to, or `nil`
    * `tree`: the parsed document, in the form that the base analyzer
      defines (`t:SdmSdk.Dialect.tree/0`)
  """

  @enforce_keys [:language, :source, :item, :tree]
  defstruct [:language, :source, :item, :tree, path: nil, artifact: nil]

  @type t :: %__MODULE__{
          language: String.t(),
          source: String.t(),
          item: String.t(),
          path: String.t() | nil,
          artifact: SdmSdk.Element.t() | nil,
          tree: SdmSdk.Dialect.tree()
        }
end
