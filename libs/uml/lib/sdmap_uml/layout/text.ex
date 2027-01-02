# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.Text do
  @moduledoc """
  Text measurement and line breaking for the layout, in columns of a
  monospace font.

  A grapheme takes one column, or two if it is wide (CJK, Hangul, fullwidth
  forms, emoji). Control characters become spaces. The layout turns columns
  into units with `SdmapUml.Layout.char_width/0`; outputs draw the text in a
  monospace font no wider than that.
  """

  @doc """
  The text with control characters replaced by spaces and invalid UTF-8 by
  the replacement character.

      iex> SdmapUml.Layout.Text.clean("a\\nb")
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

      iex> SdmapUml.Layout.Text.columns("ab")
      2

      iex> SdmapUml.Layout.Text.columns("表")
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

      iex> SdmapUml.Layout.Text.fit("abcdef", 4)
      {"abc…", "abcdef"}

      iex> SdmapUml.Layout.Text.fit("abc", 4)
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

  @doc """
  The clean text broken into lines of at most `max` columns, with lines
  after the first `indent` columns narrower (the caller draws them
  indented), and at most `limit` lines. Returns the lines and, if the
  text did not fit in `limit` lines, the full text; the last line then
  ends in "…".

  A line ends at the last good break that keeps at least half of it,
  in this order: after `.`, `$`, `#`, `/`, `,` or a space, or before `(`
  (but not `()`) or a space; then at a camelCase hump or after `_` or `-`; else at the
  limit. Spaces at a break are left out.

      iex> SdmapUml.Layout.Text.wrap("com.example.OwnerService", 14)
      {["com.example.", "OwnerService"], nil}

      iex> SdmapUml.Layout.Text.wrap("findOwnersByLastName", 12)
      {["findOwnersBy", "LastName"], nil}

      iex> SdmapUml.Layout.Text.wrap("user: User.t()", 13)
      {["user: User.", "t()"], nil}

      iex> SdmapUml.Layout.Text.wrap("abcdefgh", 3, limit: 2)
      {["abc", "de…"], "abcdefgh"}
  """
  @spec wrap(String.t(), pos_integer(), keyword()) :: {[String.t()], String.t() | nil}
  def wrap(text, max, opts \\ []) do
    text = clean(text)
    indent = Keyword.get(opts, :indent, 0)
    limit = Keyword.get(opts, :limit, 12)
    rest_max = Kernel.max(max - indent, 2)
    gs = text |> String.graphemes() |> Enum.map(&{&1, grapheme_columns(&1)})
    wrap_lines(gs, max, rest_max, limit, [], text)
  end

  # The spaces after the last break were all that was left.
  defp wrap_lines([], _max, _rest_max, _limit, [_ | _] = acc, _text),
    do: {Enum.reverse(acc), nil}

  defp wrap_lines(gs, max, rest_max, limit, acc, text) do
    cond do
      width(gs) <= max ->
        {Enum.reverse([join(gs) | acc]), nil}

      length(acc) + 1 >= limit ->
        {line, _} = gs |> join() |> fit(max)
        {Enum.reverse([line | acc]), text}

      true ->
        {line, rest} = Enum.split(gs, break_at(gs, max))
        rest = Enum.drop_while(rest, fn {g, _} -> g == " " end)
        wrap_lines(rest, rest_max, rest_max, limit, [trim_end(join(line)) | acc], text)
    end
  end

  # A line without the spaces at its end, unless it is all spaces.
  defp trim_end(line) do
    case String.trim_trailing(line, " ") do
      "" -> line
      trimmed -> trimmed
    end
  end

  defp width(gs), do: Enum.reduce(gs, 0, fn {_, w}, sum -> sum + w end)

  defp join(gs), do: Enum.map_join(gs, fn {g, _} -> g end)

  # Where a line of more than `max` columns breaks: the number of
  # graphemes it keeps, at least one.
  defp break_at(gs, max) do
    # The graphemes that fit, last first, each with the columns up to its end.
    {fitting, _} =
      Enum.reduce_while(gs, {[], 0}, fn {g, w}, {acc, used} ->
        if used + w <= max,
          do: {:cont, {[{g, used + w} | acc], used + w}},
          else: {:halt, {acc, used}}
      end)

    n = Kernel.max(length(fitting), 1)

    next =
      gs
      |> Enum.slice(length(fitting), 2)
      |> List.foldr("", fn {g, _}, next -> ahead(g, next) end)

    # Each place to break, last first: how many graphemes the line keeps,
    # the graphemes around the place and whether the line is at least half
    # as wide as it may be.
    {candidates, _} =
      fitting
      |> Enum.with_index()
      |> Enum.map_reduce(next, fn {{g, cols}, j}, after_g ->
        {{n - j, g, after_g, 2 * cols >= max}, ahead(g, after_g)}
      end)

    Enum.find_value([{:strong, true}, {:weak, true}, {:strong, false}, {:weak, false}], n, fn
      {kind, half} -> find_break(candidates, kind, half)
    end)
  end

  # What a line would begin with: a grapheme, or "()", which stays with the
  # name before it.
  defp ahead("(", ")"), do: "()"
  defp ahead(g, _next), do: g

  defp find_break(candidates, kind, half) do
    Enum.find_value(candidates, fn {kept, before, next, keeps_half} ->
      if (keeps_half or not half) and break?(kind, before, next), do: kept
    end)
  end

  defp break?(:strong, before, next),
    do: before in [".", "$", "#", "/", ",", " "] or next in ["(", " "]

  defp break?(:weak, before, next),
    do: before in ["_", "-"] or (lower?(before) and upper?(next))

  defp lower?(g), do: g =~ ~r/^[\p{Ll}\p{Nd}]$/u
  defp upper?(g), do: g =~ ~r/^\p{Lu}$/u
end
