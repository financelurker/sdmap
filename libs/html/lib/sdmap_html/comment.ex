# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Comment do
  @moduledoc """
  A comment, also one the standard reads from broken markup such as
  `<?xml …>` or `<!x>` (a "bogus comment"). `text` is what is
  between the delimiters.
  """

  @enforce_keys [:id, :text, :line, :column, :offset]
  defstruct [:id, :text, :line, :column, :offset]

  @typedoc "A comment node."
  @type t :: %__MODULE__{
          id: non_neg_integer(),
          text: String.t(),
          line: pos_integer(),
          column: pos_integer(),
          offset: non_neg_integer()
        }
end
