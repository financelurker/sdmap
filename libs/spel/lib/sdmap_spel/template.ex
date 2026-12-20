# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpel.Template do
  @moduledoc ~S"""
  A parsed template: text with embedded expressions such as
  `"Hello #{user.name}"` and Spring property placeholders such as
  `"${app.url:http://localhost}"`.

  `parts` are in source order and cover the input without gaps:

    * `%{kind: :text, text: text, offset: o, length: n}`;
    * `%{kind: :expression, node: node, offset: o, length: n}`, the whole
      `#{…}` (the node's own offset and length are those of the
      expression inside);
    * `%{kind: :placeholder, key: key, default: parts | nil, offset: o,
      length: n}`, where `default` is the text after the first `:`, parsed
      as a template of its own (placeholders only, no expressions);
    * `%{kind: :invalid, offset: o, length: n}`, an expression that does
      not parse or is not closed, with a diagnostic.

  `diagnostics` are sorted by offset, then code.
  """

  @enforce_keys [:parts]
  defstruct parts: [], diagnostics: []

  @typedoc "A part of a template."
  @type part ::
          %{kind: :text, text: String.t(), offset: non_neg_integer(), length: non_neg_integer()}
          | %{
              kind: :expression,
              node: SdmapSpel.Node.t(),
              offset: non_neg_integer(),
              length: non_neg_integer()
            }
          | %{
              kind: :placeholder,
              key: String.t(),
              default: [part()] | nil,
              offset: non_neg_integer(),
              length: non_neg_integer()
            }
          | %{kind: :invalid, offset: non_neg_integer(), length: non_neg_integer()}

  @typedoc "A parsed template."
  @type t :: %__MODULE__{parts: [part()], diagnostics: [SdmapSpel.Diagnostic.t()]}
end
