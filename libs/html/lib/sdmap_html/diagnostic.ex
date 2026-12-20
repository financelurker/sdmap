# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Diagnostic do
  @moduledoc """
  A problem found in a document: broken markup, an unsupported encoding or
  a limit that took effect. Parsing goes on after every diagnostic except
  `:input_too_large`.

  `code` names the problem. Problems of the tokenizer are named after the
  parse errors of the WHATWG HTML standard, in snake case (such as
  `:eof_in_tag` or `:duplicate_attribute`); the others are listed in
  the README. `detail` is at most a tag or attribute name or an encoding
  label as written, cut to 64 bytes; it never holds text or attribute
  values of the document, which may contain secrets.
  """

  @enforce_keys [:code, :line, :column]
  defstruct [:code, :line, :column, :detail]

  @typedoc "A diagnostic, at a line and column from 1."
  @type t :: %__MODULE__{
          code: atom(),
          line: pos_integer(),
          column: pos_integer(),
          detail: String.t() | nil
        }
end
