# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpel.Lexer do
  @moduledoc false
  # Splits an expression into tokens `{type, value, offset, length}`, with
  # offsets into the whole input. Throws `{:spel, code, offset, detail}`
  # on input it cannot split.

  @pairs %{
    "?." => :safe_navi,
    "?:" => :elvis,
    "?[" => :select,
    "![" => :project,
    "^[" => :select_first,
    "$[" => :select_last,
    "==" => {:op, "=="},
    "!=" => {:op, "!="},
    "<=" => {:op, "<="},
    ">=" => {:op, ">="},
    "&&" => {:op, "and"},
    "||" => {:op, "or"},
    "++" => {:op, "++"},
    "--" => {:op, "--"}
  }

  @singles %{
    ?( => :lparen,
    ?) => :rparen,
    ?[ => :lbracket,
    ?] => :rbracket,
    ?{ => :lcurly,
    ?} => :rcurly,
    ?, => :comma,
    ?: => :colon,
    ?. => :dot,
    ?? => :qmark,
    ?# => :hash,
    ?@ => :at,
    ?& => :amp,
    ?+ => {:op, "+"},
    ?- => {:op, "-"},
    ?* => {:op, "*"},
    ?/ => {:op, "/"},
    ?% => {:op, "%"},
    ?^ => {:op, "^"},
    ?< => {:op, "<"},
    ?> => {:op, ">"},
    ?! => {:op, "!"},
    ?= => {:op, "="}
  }

  @typedoc false
  @type token :: {atom(), term(), non_neg_integer(), non_neg_integer()}

  @spec tokens(binary(), non_neg_integer(), boolean()) :: [token()]
  def tokens(text, base, placeholders?), do: lex(text, base, placeholders?, [])

  defp lex(<<>>, _at, _ph, acc), do: Enum.reverse(acc)

  defp lex(<<c, rest::binary>>, at, ph, acc) when c in [?\s, ?\t, ?\r, ?\n],
    do: lex(rest, at + 1, ph, acc)

  defp lex(<<"${", _::binary>> = text, at, true, acc) do
    {key, default, len} = placeholder(text, at)

    lex(binary_part(text, len, byte_size(text) - len), at + len, true, [
      {:placeholder, {key, default}, at, len} | acc
    ])
  end

  defp lex(<<a, b, rest::binary>>, at, ph, acc)
       when is_map_key(@pairs, <<a, b>>) do
    lex(rest, at + 2, ph, [token(@pairs[<<a, b>>], at, 2) | acc])
  end

  defp lex(<<q, rest::binary>>, at, ph, acc) when q in [?', ?"] do
    {value, len} = string(rest, q, at, 1, [])

    lex(binary_part(rest, len - 1, byte_size(rest) - len + 1), at + len, ph, [
      {:string, value, at, len} | acc
    ])
  end

  defp lex(<<c, _::binary>> = text, at, ph, acc) when c in ?0..?9 do
    {type, len} = number(text)
    value = binary_part(text, 0, len)

    lex(binary_part(text, len, byte_size(text) - len), at + len, ph, [
      {type, value, at, len} | acc
    ])
  end

  defp lex(<<c, _::binary>> = text, at, ph, acc)
       when c in ?a..?z or c in ?A..?Z or c in [?_, ?$] or c >= 0x80 do
    len = identifier_length(text, 0)
    if len == 0, do: throw({:spel, :unexpected_character, at, nil})
    name = binary_part(text, 0, len)

    lex(binary_part(text, len, byte_size(text) - len), at + len, ph, [
      {:ident, name, at, len} | acc
    ])
  end

  defp lex(<<c, rest::binary>>, at, ph, acc) when is_map_key(@singles, c),
    do: lex(rest, at + 1, ph, [token(@singles[c], at, 1) | acc])

  defp lex(_text, at, _ph, _acc), do: throw({:spel, :unexpected_character, at, nil})

  defp token({:op, op}, at, len), do: {:op, op, at, len}
  defp token(type, at, len), do: {type, nil, at, len}

  # A quoted string: the quote doubled stands for itself.
  defp string(<<q, q, rest::binary>>, q, at, len, acc),
    do: string(rest, q, at, len + 2, [<<q>> | acc])

  defp string(<<q, _::binary>>, q, _at, len, acc),
    do: {acc |> Enum.reverse() |> IO.iodata_to_binary(), len + 1}

  defp string(<<c, rest::binary>>, q, at, len, acc), do: string(rest, q, at, len + 1, [c | acc])
  defp string(<<>>, _q, at, _len, _acc), do: throw({:spel, :unterminated_string, at, nil})

  defp identifier_length(<<c, rest::binary>>, n)
       when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?_, ?$] or c >= 0x80 do
    if c == ?$ and match?(<<"{", _::binary>>, rest),
      do: n,
      else: identifier_length(rest, n + 1)
  end

  defp identifier_length(_, n), do: n

  ## Numbers

  defp number(<<?0, x, h, _::binary>> = text)
       when x in [?x, ?X] and (h in ?0..?9 or h in ?a..?f or h in ?A..?F) do
    len = 2 + hex_length(binary_part(text, 2, byte_size(text) - 2), 0)
    long_suffix(text, len)
  end

  defp number(text) do
    int = digits(text, 0)
    rest = binary_part(text, int, byte_size(text) - int)

    {frac, rest} =
      case rest do
        <<?., d, _::binary>> when d in ?0..?9 ->
          n = 1 + digits(binary_part(rest, 1, byte_size(rest) - 1), 0)
          {n, binary_part(rest, n, byte_size(rest) - n)}

        _ ->
          {0, rest}
      end

    {exp, rest} = exponent(rest)
    len = int + frac + exp

    case rest do
      <<s, _::binary>> when s in [?f, ?F, ?d, ?D] -> {:real, len + 1}
      _ when frac > 0 or exp > 0 -> {:real, len}
      _ -> long_suffix(text, len)
    end
  end

  defp exponent(<<e, s, d, _::binary>> = rest)
       when e in [?e, ?E] and s in [?+, ?-] and d in ?0..?9 do
    n = 2 + digits(binary_part(rest, 2, byte_size(rest) - 2), 0)
    {n, binary_part(rest, n, byte_size(rest) - n)}
  end

  defp exponent(<<e, d, _::binary>> = rest) when e in [?e, ?E] and d in ?0..?9 do
    n = 1 + digits(binary_part(rest, 1, byte_size(rest) - 1), 0)
    {n, binary_part(rest, n, byte_size(rest) - n)}
  end

  defp exponent(rest), do: {0, rest}

  defp long_suffix(text, len) do
    case binary_part(text, len, byte_size(text) - len) do
      <<l, _::binary>> when l in [?l, ?L] -> {:long, len + 1}
      _ -> {:int, len}
    end
  end

  defp digits(<<d, rest::binary>>, n) when d in ?0..?9, do: digits(rest, n + 1)
  defp digits(_, n), do: n

  defp hex_length(<<d, rest::binary>>, n)
       when d in ?0..?9 or d in ?a..?f or d in ?A..?F,
       do: hex_length(rest, n + 1)

  defp hex_length(_, n), do: n

  ## Placeholders

  @doc false
  # `${key:default}` at the start of `text`: the key, the default (nil if
  # there is no `:`) and the length, up to the matching `}`; nested
  # `${…}` and `{…}` are skipped.
  @spec placeholder(binary(), non_neg_integer()) :: {String.t(), String.t() | nil, pos_integer()}
  def placeholder(<<"${", rest::binary>>, at) do
    case close(rest, 0, 0) do
      {:ok, n} ->
        inner = binary_part(rest, 0, n)
        {key, default} = split_default(inner)
        {key, default, n + 3}

      :error ->
        throw({:spel, :unclosed_placeholder, at, nil})
    end
  end

  defp close(<<"}", _::binary>>, 0, n), do: {:ok, n}
  defp close(<<"}", rest::binary>>, depth, n), do: close(rest, depth - 1, n + 1)
  defp close(<<"{", rest::binary>>, depth, n), do: close(rest, depth + 1, n + 1)
  defp close(<<_, rest::binary>>, depth, n), do: close(rest, depth, n + 1)
  defp close(<<>>, _depth, _n), do: :error

  defp split_default(inner), do: split_default(inner, 0, 0)

  defp split_default(inner, i, depth) when i < byte_size(inner) do
    case :binary.at(inner, i) do
      ?: when depth == 0 ->
        {binary_part(inner, 0, i), binary_part(inner, i + 1, byte_size(inner) - i - 1)}

      ?{ ->
        split_default(inner, i + 1, depth + 1)

      ?} ->
        split_default(inner, i + 1, depth - 1)

      _ ->
        split_default(inner, i + 1, depth)
    end
  end

  defp split_default(inner, _i, _depth), do: {inner, nil}
end
