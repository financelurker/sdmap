# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Lexer do
  @moduledoc false
  # Splits JavaScript source into tokens. A token is
  # `{type, value, offset, length, newline_before}`, with offsets into the
  # whole input:
  #
  #   * `:identifier`: the name, with `\u` escapes undone
  #   * `:keyword`: the reserved word
  #   * `:number`: the number as written
  #   * `:string`: the text, with escapes undone
  #   * `:template`: `{cooked strings, [token lists of the substitutions]}`
  #   * `:regex`: `{pattern, flags}`
  #   * `:punct`: the punctuator
  #   * `:eof`: `nil`, at the end
  #
  # Throws `{:js, code, offset, detail}` on input it cannot split, and on
  # more tokens than allowed.

  @keywords ~w(break case catch class const continue debugger default delete do else
               enum export extends false finally for function if import in instanceof
               new null return super switch this throw true try typeof var void while with)

  @puncts4 [">>>="]
  @puncts3 ~w(... === !== **= <<= >>= >>> &&= ||= ??=)
  @puncts2 ~w(=> == != <= >= && || ?? ?. ++ -- += -= *= %= &= |= ^= << >> **)
  @puncts1 ~c"{}()[];,<>+-*%&|^!~?:=.@"

  # After these tokens a `/` divides; elsewhere it starts a regular
  # expression.
  @value_keywords ~w(this super null true false)

  @typedoc false
  @type token :: {atom(), term(), non_neg_integer(), non_neg_integer(), boolean()}

  @doc false
  @spec tokens(binary(), non_neg_integer()) :: [token()]
  def tokens(text, max_tokens) do
    state = %{text: text, max: max_tokens, count: 0}
    {tokens, at, _state} = lex(state, 0, false, nil, [], :top)
    Enum.reverse([{:eof, nil, at, 0, false} | tokens])
  end

  # Lexes from `at` until the end, or, in a template substitution
  # (`mode` `{:substitution, depth}`), until its closing brace. Returns
  # the tokens in reverse, where it stopped, and the state.
  defp lex(state, at, nl, prev, acc, mode) do
    text = state.text

    if at >= byte_size(text) do
      case mode do
        :top -> {acc, at, state}
        {:substitution, _} -> throw({:js, :unterminated_template, at, nil})
      end
    else
      step(state, at, nl, prev, acc, mode, :binary.at(text, at))
    end
  end

  defp step(state, at, nl, prev, acc, mode, c) when c in [?\s, ?\t, 0x0B, 0x0C],
    do: lex(state, at + 1, nl, prev, acc, mode)

  defp step(state, at, _nl, prev, acc, mode, c) when c in [?\n, ?\r],
    do: lex(state, at + 1, true, prev, acc, mode)

  defp step(state, at, nl, prev, acc, mode, c) when c >= 0x80,
    do: wide(state, at, nl, prev, acc, mode)

  defp step(state, at, nl, prev, acc, mode, ?/), do: slash(state, at, nl, prev, acc, mode)

  defp step(state, at, _nl, _prev, acc, {:substitution, 0}, ?}), do: {acc, at, state}

  defp step(state, at, nl, _prev, acc, mode, c) when c in [?', ?"] do
    {value, len} = string(state.text, at + 1, c, at, [])
    emit(state, {:string, value, at, len + 1, nl}, mode, acc)
  end

  defp step(state, at, nl, _prev, acc, mode, ?`) do
    {value, len, state} = template(state, at)
    emit(state, {:template, value, at, len, nl}, mode, acc)
  end

  defp step(state, at, nl, _prev, acc, mode, c) do
    cond do
      digit?(c) or (c == ?. and digit?(next(state, at + 1))) ->
        len = number(state.text, at)
        emit(state, {:number, binary_part(state.text, at, len), at, len, nl}, mode, acc)

      ident_start?(c) or c == ?\\ ->
        {name, len} = identifier(state.text, at)
        emit(state, {word_type(state.text, name, at, len), name, at, len, nl}, mode, acc)

      true ->
        punct(state, at, nl, acc, mode)
    end
  end

  # A `/`: a comment, a regular expression, or a punctuator.
  defp slash(state, at, nl, prev, acc, mode) do
    case next(state, at + 1) do
      ?/ ->
        lex(state, line_end(state.text, at + 2), nl, prev, acc, mode)

      ?* ->
        {to, has_nl} = comment_end(state.text, at + 2, at)
        lex(state, to, nl or has_nl, prev, acc, mode)

      _ ->
        if regex_allowed?(prev) do
          {value, len} = regex(state.text, at)
          emit(state, {:regex, value, at, len, nl}, mode, acc)
        else
          punct(state, at, nl, acc, mode)
        end
    end
  end

  # A reserved word written with an escape is a name.
  defp word_type(text, name, at, len) do
    if name in @keywords and :binary.match(binary_part(text, at, len), "\\") == :nomatch,
      do: :keyword,
      else: :identifier
  end

  # A code point of more than one byte: white space, a line terminator,
  # or part of an identifier.
  defp wide(state, at, nl, prev, acc, mode) do
    case binary_part(state.text, at, byte_size(state.text) - at) do
      <<cp::utf8, _::binary>> when cp in [0x2028, 0x2029] ->
        lex(state, at + utf8_size(cp), true, prev, acc, mode)

      <<cp::utf8, _::binary>> ->
        if space?(cp) do
          lex(state, at + utf8_size(cp), nl, prev, acc, mode)
        else
          {name, len} = identifier(state.text, at)
          emit(state, {:identifier, name, at, len, nl}, mode, acc)
        end

      _ ->
        throw({:js, :unexpected_character, at, nil})
    end
  end

  defp emit(state, token, mode, acc) do
    count = state.count + 1
    if count > state.max, do: throw({:js, :limit_exceeded, elem(token, 2), "max_tokens"})
    state = %{state | count: count}
    {_, _, at, len, _} = token

    mode =
      case {mode, token} do
        {{:substitution, d}, {:punct, "{", _, _, _}} -> {:substitution, d + 1}
        {{:substitution, d}, {:punct, "}", _, _, _}} -> {:substitution, d - 1}
        _ -> mode
      end

    lex(state, at + len, false, token, [token | acc], mode)
  end

  defp next(state, at) when at < byte_size(state.text), do: :binary.at(state.text, at)
  defp next(_state, _at), do: nil

  defp regex_allowed?(nil), do: true
  defp regex_allowed?({:punct, p, _, _, _}), do: p not in [")", "]", "}"]
  defp regex_allowed?({:keyword, k, _, _, _}), do: k not in @value_keywords
  defp regex_allowed?(_), do: false

  ## Comments

  defp line_end(text, at) do
    cond do
      at >= byte_size(text) -> at
      :binary.at(text, at) in [?\n, ?\r] -> at
      true -> line_end(text, at + 1)
    end
  end

  defp comment_end(text, at, start), do: comment_end(text, at, start, false)

  defp comment_end(text, at, start, _nl) when at + 1 >= byte_size(text),
    do: throw({:js, :unterminated_comment, start, nil})

  defp comment_end(text, at, start, nl) do
    case binary_part(text, at, 2) do
      "*/" -> {at + 2, nl}
      <<c, _>> when c in [?\n, ?\r] -> comment_end(text, at + 1, start, true)
      _ -> comment_end(text, at + 1, start, nl)
    end
  end

  ## Strings

  # The decoded text and the bytes after the opening quote, the closing
  # quote included.
  defp string(text, at, quote, start, acc) do
    case rest(text, at) do
      <<^quote, _::binary>> ->
        {acc |> Enum.reverse() |> IO.iodata_to_binary(), at - start}

      <<c, _::binary>> when c in [?\n, ?\r] ->
        throw({:js, :unterminated_string, start, nil})

      <<?\\, _::binary>> ->
        {piece, len} = escape(text, at + 1, start)
        string(text, at + 1 + len, quote, start, [piece | acc])

      <<c::utf8, _::binary>> ->
        string(text, at + utf8_size(c), quote, start, [<<c::utf8>> | acc])

      <<c, _::binary>> ->
        string(text, at + 1, quote, start, [<<c>> | acc])

      <<>> ->
        throw({:js, :unterminated_string, start, nil})
    end
  end

  @simple_escapes %{?n => "\n", ?t => "\t", ?r => "\r", ?b => "\b", ?f => "\f", ?v => "\v"}

  # An escape after `\`: its text and the bytes it takes after the `\`.
  defp escape(text, at, start) do
    case rest(text, at) do
      <<c, _::binary>> when c in [?\n, ?\r] -> {"", line_break_size(text, at)}
      <<c, _::binary>> when is_map_key(@simple_escapes, c) -> {@simple_escapes[c], 1}
      <<"0", _::binary>> -> zero_escape(text, at)
      <<"x", _::binary>> -> hex_escape(text, at + 1, start)
      <<"u", _::binary>> -> unicode(text, at + 1, start)
      <<c::utf8, _::binary>> -> {<<c::utf8>>, utf8_size(c)}
      <<c, _::binary>> -> {<<c>>, 1}
      <<>> -> throw({:js, :unterminated_string, start, nil})
    end
  end

  defp line_break_size(text, at),
    do: if(rest(text, at) |> String.starts_with?("\r\n"), do: 2, else: 1)

  # `\0` is NUL unless a digit follows (a legacy octal escape, taken as
  # the digit).
  defp zero_escape(text, at) do
    if digit?(next(%{text: text}, at + 1)), do: {"0", 1}, else: {<<0>>, 1}
  end

  defp hex_escape(text, at, start) do
    case rest(text, at) do
      <<h1, h2, _::binary>> ->
        if hex_digit?(h1) and hex_digit?(h2),
          do: {code_point(String.to_integer(<<h1, h2>>, 16)), 3},
          else: throw({:js, :invalid_escape, start, nil})

      _ ->
        throw({:js, :invalid_escape, start, nil})
    end
  end

  defp unicode(text, at, start) do
    {cp, len} = unicode_escape(text, at, start)
    {code_point(cp), len + 1}
  end

  # `XXXX` or `{X…}` after `\u`: the code point and its bytes.
  defp unicode_escape(text, at, start) do
    case rest(text, at) do
      <<"{", _::binary>> -> braced_escape(text, at, start)
      <<a, b, c, d, _::binary>> -> four_hex(<<a, b, c, d>>, start)
      _ -> throw({:js, :invalid_escape, start, nil})
    end
  end

  defp braced_escape(text, at, start) do
    close = scan(text, at + 1, &hex_digit?/1)
    digits = close - at - 1

    with true <- digits in 1..6 and next(%{text: text}, close) == ?},
         cp when cp <= 0x10FFFF <- String.to_integer(binary_part(text, at + 1, digits), 16) do
      {cp, close + 1 - at}
    else
      _ -> throw({:js, :invalid_escape, start, nil})
    end
  end

  defp four_hex(digits, start) do
    if digits |> :binary.bin_to_list() |> Enum.all?(&hex_digit?/1),
      do: {String.to_integer(digits, 16), 4},
      else: throw({:js, :invalid_escape, start, nil})
  end

  # Lone surrogates have no UTF-8 form; they become U+FFFD.
  defp code_point(cp) when cp in 0xD800..0xDFFF, do: <<0xFFFD::utf8>>
  defp code_point(cp), do: <<cp::utf8>>

  ## Templates

  # A template literal at `at`: `{cooked strings, substitutions}`, its
  # length, and the state with the tokens of the substitutions counted.
  defp template(state, at), do: template(state, at + 1, at, [], [], [])

  defp template(state, at, start, piece, strings, subs) do
    text = state.text

    case rest(text, at) do
      <<"`", _::binary>> ->
        strings = Enum.reverse([cooked(piece) | strings])
        {{strings, Enum.reverse(subs)}, at + 1 - start, state}

      <<"${", _::binary>> ->
        {tokens, close, state} = lex(state, at + 2, false, nil, [], {:substitution, 0})
        eof = {:eof, nil, close, 0, false}

        template(state, close + 1, start, [], [cooked(piece) | strings], [
          Enum.reverse([eof | tokens]) | subs
        ])

      <<?\\, _::binary>> ->
        {value, len} = escape(text, at + 1, start)
        template(state, at + 1 + len, start, [value | piece], strings, subs)

      <<"\r\n", _::binary>> ->
        template(state, at + 2, start, ["\n" | piece], strings, subs)

      <<c::utf8, _::binary>> ->
        template(state, at + utf8_size(c), start, [<<c::utf8>> | piece], strings, subs)

      <<c, _::binary>> ->
        template(state, at + 1, start, [<<c>> | piece], strings, subs)

      <<>> ->
        throw({:js, :unterminated_template, start, nil})
    end
  end

  defp cooked(piece), do: piece |> Enum.reverse() |> IO.iodata_to_binary()

  ## Regular expressions

  defp regex(text, at) do
    stop = regex_body(text, at + 1, at, false)
    flags_end = scan(text, stop + 1, &ident_part?/1)
    pattern = binary_part(text, at + 1, stop - at - 1)
    flags = binary_part(text, stop + 1, flags_end - stop - 1)
    {{pattern, flags}, flags_end - at}
  end

  # Where the closing `/` is: not escaped, not in a class.
  defp regex_body(text, at, start, class?) do
    case rest(text, at) do
      <<"/", _::binary>> when not class? -> at
      <<"[", _::binary>> -> regex_body(text, at + 1, start, true)
      <<"]", _::binary>> -> regex_body(text, at + 1, start, false)
      <<"\\", c, _::binary>> when c not in [?\n, ?\r] -> regex_body(text, at + 2, start, class?)
      <<c, _::binary>> when c in [?\n, ?\r] -> throw({:js, :unterminated_regex, start, nil})
      <<_, _::binary>> -> regex_body(text, at + 1, start, class?)
      <<>> -> throw({:js, :unterminated_regex, start, nil})
    end
  end

  ## Numbers

  # The length of the number at `at`.
  defp number(text, at) do
    len =
      case rest(text, at) do
        <<"0", x, _::binary>> when x in ~c"xX" -> prefixed(text, at, &hex?/1)
        <<"0", o, _::binary>> when o in ~c"oO" -> prefixed(text, at, &(&1 in ?0..?7 or &1 == ?_))
        <<"0", b, _::binary>> when b in ~c"bB" -> prefixed(text, at, &(&1 in [?0, ?1, ?_]))
        _ -> decimal(text, at)
      end

    if ident_part?(next(%{text: text}, at + len)),
      do: throw({:js, :invalid_number, at, nil}),
      else: len
  end

  defp prefixed(text, at, digit?) do
    stop = scan(text, at + 2, digit?)
    if stop == at + 2, do: throw({:js, :invalid_number, at, nil})
    if next(%{text: text}, stop) == ?n, do: stop + 1 - at, else: stop - at
  end

  defp decimal(text, at) do
    int = scan(text, at, &(digit?(&1) or &1 == ?_))
    big? = next(%{text: text}, int) == ?n

    if big? do
      int + 1 - at
    else
      frac =
        if next(%{text: text}, int) == ?.,
          do: scan(text, int + 1, &(digit?(&1) or &1 == ?_)),
          else: int

      exponent(text, frac) - at
    end
  end

  defp exponent(text, at) do
    case rest(text, at) do
      <<e, s, d, _::binary>> when e in ~c"eE" and s in ~c"+-" and d in ?0..?9 ->
        scan(text, at + 2, &(digit?(&1) or &1 == ?_))

      <<e, d, _::binary>> when e in ~c"eE" and d in ?0..?9 ->
        scan(text, at + 1, &(digit?(&1) or &1 == ?_))

      _ ->
        at
    end
  end

  ## Identifiers

  # The name (escapes undone) and the length of the identifier at `at`.
  defp identifier(text, at), do: identifier(text, at, at, [])

  defp identifier(text, at, start, acc) do
    case rest(text, at) do
      <<"\\u", _::binary>> ->
        {cp, len} = unicode_escape(text, at + 2, at)
        identifier(text, at + 2 + len, start, [code_point(cp) | acc])

      <<c, _::binary>> when c < 0x80 ->
        if ident_part?(c),
          do: identifier(text, at + 1, start, [<<c>> | acc]),
          else: done(acc, at, start)

      <<cp::utf8, _::binary>> ->
        if space?(cp) or cp in [0x2028, 0x2029],
          do: done(acc, at, start),
          else: identifier(text, at + utf8_size(cp), start, [<<cp::utf8>> | acc])

      _ ->
        done(acc, at, start)
    end
  end

  defp done([], at, _start), do: throw({:js, :unexpected_character, at, nil})
  defp done(acc, at, start), do: {acc |> Enum.reverse() |> IO.iodata_to_binary(), at - start}

  ## Punctuators

  defp punct(state, at, nl, acc, mode) do
    text = state.text
    left = byte_size(text) - at

    p =
      Enum.find_value([{4, @puncts4}, {3, @puncts3}, {2, @puncts2}], fn {n, list} ->
        candidate = left >= n && binary_part(text, at, n)

        if candidate in list and not (candidate == "?." and not optional_chain?(text, at, left)),
          do: candidate
      end) || single(text, at)

    emit(state, {:punct, p, at, byte_size(p), nl}, mode, acc)
  end

  defp single(text, at) do
    case binary_part(text, at, min(2, byte_size(text) - at)) do
      "/=" -> "/="
      <<c, _::binary>> when c == ?/ or c in @puncts1 -> <<c>>
      _ -> throw({:js, :unexpected_character, at, nil})
    end
  end

  # `?.` is optional chaining unless a digit follows (`a?.5:b`).
  defp optional_chain?(text, at, left) do
    left >= 2 and binary_part(text, at, 2) == "?." and
      not (left >= 3 and digit?(:binary.at(text, at + 2)))
  end

  ## Characters

  defp rest(text, at) when at >= byte_size(text), do: <<>>
  defp rest(text, at), do: binary_part(text, at, byte_size(text) - at)

  defp scan(text, at, fun) do
    if at < byte_size(text) and fun.(:binary.at(text, at)), do: scan(text, at + 1, fun), else: at
  end

  defp digit?(c), do: is_integer(c) and c in ?0..?9
  defp hex?(c), do: hex_digit?(c) or c == ?_
  defp hex_digit?(c), do: is_integer(c) and (c in ?0..?9 or c in ?a..?f or c in ?A..?F)

  defp ident_start?(c),
    do: is_integer(c) and (c in ?a..?z or c in ?A..?Z or c in [?$, ?_] or c >= 0x80)

  defp ident_part?(c), do: ident_start?(c) or digit?(c)

  defp space?(cp),
    do:
      cp in [0xA0, 0xFEFF, 0x1680, 0x202F, 0x205F, 0x3000] or
        (cp >= 0x2000 and cp <= 0x200A)

  defp utf8_size(cp) when cp < 0x80, do: 1
  defp utf8_size(cp) when cp < 0x800, do: 2
  defp utf8_size(cp) when cp < 0x10000, do: 3
  defp utf8_size(_cp), do: 4
end
