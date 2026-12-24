# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.Document do
  @moduledoc """
  One document as a dialect gets it from its base analyzer.

    * `language`: the language of the document, such as `html`
    * `source`, `item`: the snapshot source it was read from and what it
      was read by: an item key, or, for a file read through its source
      (`SdmapSdk.Analyzer.file_reader/2`), its path
    * `path`: its path in its source, such as
      `BOOT-INF/classes/templates/owners/ownerDetails.html` in a JAR, or
      `nil`
    * `key`: its key, as the base analyzer gives it to the screen it
      describes, such as `templates/owners/ownerDetails.html`, or `nil`
    * `artifact`: the element of the artifact it belongs to, or `nil`
    * `tree`: the parsed document, in the form that the base analyzer
      defines (`t:SdmapSdk.Dialect.tree/0`)
    * `read`: a function that returns the bytes of another file of the
      same source by its path in the source, such as
      `BOOT-INF/classes/messages.properties`, as `{:ok, bytes}` or
      `{:error, reason}`; or `nil` if the base analyzer offers none. It
      reads the snapshot within the limits of the source's connector, so
      its result depends only on the input. A dialect reads files only
      through it.
  """

  @enforce_keys [:language, :source, :item, :tree]
  defstruct [:language, :source, :item, :tree, path: nil, key: nil, artifact: nil, read: nil]

  @type t :: %__MODULE__{
          language: String.t(),
          source: String.t(),
          item: String.t(),
          path: String.t() | nil,
          key: String.t() | nil,
          artifact: SdmapSdk.Element.t() | nil,
          tree: SdmapSdk.Dialect.tree(),
          read: (String.t() -> {:ok, binary()} | {:error, term()}) | nil
        }
end
