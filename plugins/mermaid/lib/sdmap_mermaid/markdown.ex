# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMermaid.Markdown do
  @moduledoc """
  Escaping of untrusted text for the Markdown that the output writes.
  """

  @doc """
  Escapes text for Markdown inside a line that starts with other text: the
  characters of emphasis, code, links, images, tables, headings and
  strikethrough with a backslash, `<`, `>` and `&` as HTML entities, line
  breaks and other control characters as spaces, so untrusted names cannot
  add links, HTML, code or new blocks.

      iex> SdmapMermaid.Markdown.escape("[x](y) <b>")
      "\\\\[x\\\\]\\\\(y\\\\) &lt;b&gt;"
  """
  @spec escape(String.t()) :: String.t()
  def escape(text) do
    text
    |> String.replace_invalid()
    |> String.to_charlist()
    |> Enum.map(&escape_char/1)
    |> IO.iodata_to_binary()
  end

  defp escape_char(?<), do: "&lt;"
  defp escape_char(?>), do: "&gt;"
  defp escape_char(?&), do: "&amp;"
  defp escape_char(c) when c < 0x20 or c == 0x7F or c in 0x80..0x9F, do: " "
  defp escape_char(c) when c in ~c"\\`*_{}[]()#+!|~", do: [?\\, c]
  defp escape_char(c), do: <<c::utf8>>
end
