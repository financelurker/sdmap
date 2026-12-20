# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Doctype do
  @moduledoc """
  A document type declaration, such as `<!DOCTYPE html>`. `name` is in
  lower case; the identifiers are `nil` when missing.
  """

  @enforce_keys [:id, :line, :column, :offset]
  defstruct [:id, :name, :public_id, :system_id, :line, :column, :offset]

  @typedoc "A document type node."
  @type t :: %__MODULE__{
          id: non_neg_integer(),
          name: String.t() | nil,
          public_id: String.t() | nil,
          system_id: String.t() | nil,
          line: pos_integer(),
          column: pos_integer(),
          offset: non_neg_integer()
        }
end
