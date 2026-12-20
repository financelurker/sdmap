# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpel.Diagnostic do
  @moduledoc """
  A problem found in an expression or template: a syntax error or a limit
  that took effect.

  `code` names the problem (see the README for the list). `offset` is the
  byte offset in the input from 0, `line` and `column` count from 1, the
  column in code points. `detail` is at most the kind of token that was
  found or expected, an operator, or the name of a limit; it never holds
  text of the input, which may contain secrets.
  """

  @enforce_keys [:code, :offset, :line, :column]
  defstruct [:code, :offset, :line, :column, :detail]

  @typedoc "A diagnostic at a byte offset, line and column."
  @type t :: %__MODULE__{
          code: atom(),
          offset: non_neg_integer(),
          line: pos_integer(),
          column: pos_integer(),
          detail: String.t() | nil
        }
end
