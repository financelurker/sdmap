# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.UiDiagnostic do
  @moduledoc """
  Something a dialect could not recognize in a document, such as an
  expression that does not resolve to an address. The base analyzer
  records it in the attribute `diagnostics` of the screen or area that
  holds `node` (or of the screen, if `node` is `nil`), with the dialect's
  type as `analyzer` (`SdmapSdk.Ui.diagnostic/3`).

  `code` is a word, such as `unresolved_address` or
  `unknown_dialect_attribute`; `detail` a short constant text as written,
  such as the attribute's name, never code or a configuration value;
  `line` and `column` from 1, if known.
  """

  @enforce_keys [:code]
  defstruct [:code, node: nil, detail: nil, line: nil, column: nil]

  @type t :: %__MODULE__{
          code: String.t(),
          node: SdmapSdk.Dialect.node_ref() | nil,
          detail: String.t() | nil,
          line: pos_integer() | nil,
          column: pos_integer() | nil
        }
end
