# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Diagnostic do
  @moduledoc """
  Why a piece of JavaScript could not be parsed: a syntax error, syntax
  that the parser does not read (`:unsupported_syntax`), or a limit that
  took effect.

  `code` names the problem (see the README for the list). `offset` is the
  byte offset in the input from 0, `line` and `column` count from 1, the
  column in code points. `detail` is at most the kind of token that was
  found, a keyword or punctuator, or the name of a limit; it never holds
  names, strings or other text of the input, which may contain secrets.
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
