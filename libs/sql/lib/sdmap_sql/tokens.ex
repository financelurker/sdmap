# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSql.Tokens do
  @moduledoc "Steps over the tokens of a statement (`SdmapSql`) that its readers share."

  @doc "The tokens after those of `words` (upper case) at their start."
  @spec skip_words([tuple()], [String.t()]) :: [tuple()]
  def skip_words([{:word, w} | rest] = tokens, words) do
    if String.upcase(w) in words, do: skip_words(rest, words), else: tokens
  end

  def skip_words(tokens, _words), do: tokens

  @doc "The tokens up to the parenthesis that closes the one already read."
  @spec parenthesized([tuple()]) :: {:ok, [tuple()]} | :error
  def parenthesized(tokens), do: parenthesized(tokens, 0, [])

  defp parenthesized([], _depth, _acc), do: :error
  defp parenthesized([{:punct, ?)} | _], 0, acc), do: {:ok, Enum.reverse(acc)}

  defp parenthesized([{:punct, ?)} = t | rest], depth, acc),
    do: parenthesized(rest, depth - 1, [t | acc])

  defp parenthesized([{:punct, ?(} = t | rest], depth, acc),
    do: parenthesized(rest, depth + 1, [t | acc])

  defp parenthesized([t | rest], depth, acc), do: parenthesized(rest, depth, [t | acc])
end
