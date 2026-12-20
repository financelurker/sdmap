# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Attribute do
  @moduledoc """
  An attribute of an element. `name` is in lower case; `value` has its
  character references decoded, and is `""` for an attribute without a
  value. `line`, `column` and `offset` are where the name begins.
  `value_offset` and `value_length` are the bytes of the value in the
  file, without quotes and before character references are decoded
  (`nil` and `0` without a value).
  """

  @enforce_keys [:name, :value, :line, :column, :offset]
  defstruct [:name, :value, :line, :column, :offset, value_offset: nil, value_length: 0]

  @typedoc "An attribute."
  @type t :: %__MODULE__{
          name: String.t(),
          value: String.t(),
          line: pos_integer(),
          column: pos_integer(),
          offset: non_neg_integer(),
          value_offset: non_neg_integer() | nil,
          value_length: non_neg_integer()
        }
end
