# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCypher.Lexer do
  @moduledoc """
  Splits a Cypher query into tokens. Values (strings, numbers, parameters)
  become `:value`, without their text; comments and spaces are left out.
  """

  @typedoc """
  A token: a name as written (`:name`) or in backticks (`:quoted`, which is
  never a keyword), a punctuation character, or a value.
  """
  @type token :: {:name, String.t()} | {:quoted, String.t()} | char() | :value

  defguardp is_letter(c) when c in ?a..?z or c in ?A..?Z or c == ?_ or c >= 128
  defguardp is_digit(c) when c in ?0..?9

  @doc ~S"""
  The tokens of a query, or an error if there are more than `max`.

      iex> SdmapCypher.Lexer.tokens("(n:`My Label` {a: 'x'}) // rest", 100)
      {:ok, [?(, {:name, "n"}, ?:, {:quoted, "My Label"}, ?{, {:name, "a"}, ?:, :value, ?}, ?)]}

      iex> SdmapCypher.Lexer.tokens("a b c", 2)
      {:error, :limit_exceeded}
  """
  @spec tokens(String.t(), non_neg_integer()) :: {:ok, [token()]} | {:error, :limit_exceeded}
  def tokens(text, max) when is_binary(text), do: lex(text, [], max)

  defp lex(<<>>, acc, _left), do: {:ok, Enum.reverse(acc)}
  defp lex(<<c, rest::binary>>, acc, left) when c in ~c" \t\r\n\f\v", do: lex(rest, acc, left)
  defp lex("//" <> rest, acc, left), do: lex(line_end(rest), acc, left)
  defp lex("/*" <> rest, acc, left), do: lex(comment_end(rest), acc, left)
  defp lex(_text, _acc, 0), do: {:error, :limit_exceeded}

  defp lex(<<q, rest::binary>>, acc, left) when q in [?', ?"],
    do: lex(string_end(rest, q), [:value | acc], left - 1)

  defp lex(<<?`, rest::binary>>, acc, left) do
    {name, rest} = quoted(rest, [])
    lex(rest, [{:quoted, name} | acc], left - 1)
  end

  # `$name` and `$1` are values; `$(…)` computes a label.
  defp lex(<<?$, c, _::binary>> = text, acc, left) when is_letter(c) or is_digit(c) or c == ?` do
    <<?$, rest::binary>> = text

    rest =
      if c == ?`,
        do: rest |> binary_part(1, byte_size(rest) - 1) |> quoted([]) |> elem(1),
        else: rest |> word(0) |> elem(1)

    lex(rest, [:value | acc], left - 1)
  end

  defp lex(<<c, _::binary>> = text, acc, left) when is_letter(c) do
    {name, rest} = word(text, 0)
    lex(rest, [{:name, name} | acc], left - 1)
  end

  defp lex(<<c, _::binary>> = text, acc, left) when is_digit(c),
    do: lex(text |> word(0) |> elem(1), [:value | acc], left - 1)

  defp lex(<<c, rest::binary>>, acc, left), do: lex(rest, [c | acc], left - 1)

  defp word(text, n) do
    case text do
      <<_::binary-size(^n), c, _::binary>> when is_letter(c) or is_digit(c) ->
        word(text, n + 1)

      <<name::binary-size(^n), rest::binary>> ->
        {name, rest}
    end
  end

  # A doubled backtick stands for itself.
  defp quoted("``" <> rest, acc), do: quoted(rest, [?` | acc])
  defp quoted("`" <> rest, acc), do: {text(acc), rest}
  defp quoted(<<c, rest::binary>>, acc), do: quoted(rest, [c | acc])
  defp quoted(<<>>, acc), do: {text(acc), <<>>}

  defp text(bytes), do: bytes |> Enum.reverse() |> :erlang.list_to_binary()

  defp string_end(<<?\\, _, rest::binary>>, q), do: string_end(rest, q)
  defp string_end(<<q, rest::binary>>, q), do: rest
  defp string_end(<<_, rest::binary>>, q), do: string_end(rest, q)
  defp string_end(<<>>, _q), do: <<>>

  defp line_end(<<c, rest::binary>>) when c in [?\n, ?\r], do: rest
  defp line_end(<<_, rest::binary>>), do: line_end(rest)
  defp line_end(<<>>), do: <<>>

  defp comment_end("*/" <> rest), do: rest
  defp comment_end(<<_, rest::binary>>), do: comment_end(rest)
  defp comment_end(<<>>), do: <<>>
end
