# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Text do
  @moduledoc """
  Text. `text` has its character references decoded, except in
  `<script>`, `<style>` and the other raw text elements, where it is as
  written. Line breaks are `\\n` (`\\r\\n` and `\\r` in the file become
  `\\n`). `offset` and `length` are its bytes in the file; adjacent text
  is one node only if it is contiguous in the file.
  """

  @enforce_keys [:id, :text, :line, :column, :offset, :length]
  defstruct [:id, :text, :line, :column, :offset, :length]

  @typedoc "A text node."
  @type t :: %__MODULE__{
          id: non_neg_integer(),
          text: String.t(),
          line: pos_integer(),
          column: pos_integer(),
          offset: non_neg_integer(),
          length: non_neg_integer()
        }
end
