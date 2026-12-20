# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.Include do
  @moduledoc """
  A node shows the fragment `fragment` of the document whose key is
  `document` (the same key the base analyzer gives documents, such as
  `templates/fragments/layout.html`; the node's own document for a
  fragment of the same file), such as Thymeleaf's
  `th:replace="~{fragments/layout :: nav}"`.

  `mode` is `:replace` if the fragment takes the node's place (the node
  itself is not shown), `:insert` if it is shown inside the node.
  `conditional` is `true` if the node is shown only under a condition.
  The base analyzer links the screen or area that shows it to the
  fragment's shared area with `includes`, or reports the include if the
  artifact has no such fragment.
  """

  @enforce_keys [:node, :document, :fragment]
  defstruct [:node, :document, :fragment, mode: :replace, conditional: false]

  @type t :: %__MODULE__{
          node: SdmapSdk.Dialect.node_ref(),
          document: String.t(),
          fragment: String.t(),
          mode: :replace | :insert,
          conditional: boolean()
        }
end
