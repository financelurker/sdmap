# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Document do
  @moduledoc """
  A parsed document: the top-level nodes in `children`, the encoding it
  was read with and how that was determined, the diagnostics sorted by
  line, column, code and detail, and the number of nodes in the tree.
  """

  @enforce_keys [:children, :encoding, :encoding_source, :diagnostics, :node_count]
  defstruct [:children, :encoding, :encoding_source, :diagnostics, :node_count]

  @typedoc "A parsed document."
  @type t :: %__MODULE__{
          children: [SdmapHtml.tree_node()],
          encoding: SdmapHtml.Encoding.name(),
          encoding_source: SdmapHtml.Encoding.source(),
          diagnostics: [SdmapHtml.Diagnostic.t()],
          node_count: non_neg_integer()
        }
end
