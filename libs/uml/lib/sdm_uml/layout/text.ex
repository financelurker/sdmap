# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Layout.Text do
  @moduledoc """
  Text measurement for the layout, in columns of a monospace font.

  A grapheme takes one column, or two if it is wide (CJK, Hangul, fullwidth
  forms, emoji). Control characters become spaces. The layout turns columns
  into units with `SdmUml.Layout.char_width/0`; outputs draw the text in a
  monospace font no wider than that.
  """

  @doc """
  The text with control characters replaced by spaces and invalid UTF-8 by
  the replacement character.

      iex> SdmUml.Layout.Text.clean("a\\nb")
      "a b"
  """
  @spec clean(String.t()) :: String.t()
  def clean(text), do: text |> clean([]) |> IO.iodata_to_binary()

  defp clean(<<>>, acc), do: Enum.reverse(acc)
  defp clean(<<c::utf8, rest::binary>>, acc) when c < 32 or c == 127, do: clean(rest, [" " | acc])
  defp clean(<<c::utf8, rest::binary>>, acc), do: clean(rest, [<<c::utf8>> | acc])
  defp clean(<<_invalid, rest::binary>>, acc), do: clean(rest, ["�" | acc])

  @doc """
  The width of a clean text in columns.

      iex> SdmUml.Layout.Text.columns("ab")
      2

      iex> SdmUml.Layout.Text.columns("表")
      2
  """
  @spec columns(String.t()) :: non_neg_integer()
  def columns(text) do
    text |> String.graphemes() |> Enum.reduce(0, &(&2 + grapheme_columns(&1)))
  end

  defp grapheme_columns(<<c::utf8, _::binary>>), do: if(wide?(c), do: 2, else: 1)

  defp wide?(c) do
    c in 0x1100..0x115F or c in 0x2E80..0xA4CF or c in 0xAC00..0xD7A3 or c in 0xF900..0xFAFF or
      c in 0xFE30..0xFE4F or c in 0xFF00..0xFF60 or c in 0xFFE0..0xFFE6 or c in 0x1F300..0x1FAFF or
      c in 0x20000..0x3FFFD
  end

  @doc """
  The clean text cut to at most `max` columns: `{text, nil}` if it fits,
  otherwise `{shortened text ending in "…", full text}`.

      iex> SdmUml.Layout.Text.fit("abcdef", 4)
      {"abc…", "abcdef"}

      iex> SdmUml.Layout.Text.fit("abc", 4)
      {"abc", nil}
  """
  @spec fit(String.t(), pos_integer()) :: {String.t(), String.t() | nil}
  def fit(text, max) do
    text = clean(text)

    if columns(text) <= max do
      {text, nil}
    else
      {kept, _} = text |> String.graphemes() |> Enum.reduce_while({[], 0}, &keep(&1, &2, max - 1))
      {(kept |> Enum.reverse() |> Enum.join()) <> "…", text}
    end
  end

  defp keep(g, {acc, used}, max) do
    w = grapheme_columns(g)
    if used + w <= max, do: {:cont, {[g | acc], used + w}}, else: {:halt, {acc, used}}
  end
end
