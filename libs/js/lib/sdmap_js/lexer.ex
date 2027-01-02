# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Lexer do
  @moduledoc false
  # Reads one token of JavaScript or TypeScript source at a time. Where the
  # meaning of a character depends on the syntax around it, the parser asks for
  # it: a `/` is a punctuator until `regex/2` reads a regular expression
  # there, a `>` stands alone until `greater/2` joins what follows it, and the
  # text of templates and JSX is read by `template/3` and `jsx_text/2`.
  #
  # A token is `{type, value, start, stop, newline_before}`, with byte offsets:
  #
  #   * `:name`: a name that is no reserved word, with `\u` escapes undone
  #   * `:keyword`: a reserved word
  #   * `:private`: a name after `#`, such as `"#count"`
  #   * `:number`: the number as written
  #   * `:string`: the text, with escapes undone
  #   * `:template`: the start of a template literal, the backtick
  #   * `:punct`: the punctuator
  #   * `:eof`: `nil`, at the end
  #
  # Throws `{:js, code, offset, detail}` on input that is no token.

  @keywords Map.from_keys(
              ~w(break case catch class const continue debugger default delete do else
                 enum export extends false finally for function if import in instanceof
                 new null return super switch this throw true try typeof var void while with),
              true
            )

  @typedoc false
  @type token ::
          {type :: atom(), value :: String.t() | nil, start :: non_neg_integer(),
           stop :: non_neg_integer(), newline_before :: boolean()}

  defguardp is_digit(c) when c in ?0..?9
  defguardp is_hex(c) when c in ?0..?9 or c in ?a..?f or c in ?A..?F

  defguardp is_start(c)
            when c in ?a..?z or c in ?A..?Z or c == ?$ or c == ?_

  defguardp is_part(c) when is_start(c) or is_digit(c)

  @doc false
  # The token at `at` or after it. `script?`: `<!--` and `-->` start comments, as they
  # do in scripts but not in modules.
  @spec token(binary(), non_neg_integer(), boolean()) :: token()
  def token(text, at, script?), do: skip(rest(text, at), at, at == 0, text, script?)

  @doc false
  # Where a file starts: after its first line if that names an interpreter (`#!`).
  @spec start(binary()) :: non_neg_integer()
  def start(<<"#!", rest::binary>>), do: first_line(rest, 2)
  def start(_text), do: 0

  defp first_line(<<c, _::binary>>, at) when c in [?\n, ?\r], do: at
  defp first_line(<<0xE2, 0x80, c, _::binary>>, at) when c in [0xA8, 0xA9], do: at
  defp first_line(<<_, rest::binary>>, at), do: first_line(rest, at + 1)
  defp first_line(<<>>, at), do: at

  ## White space and comments

  defp skip(<<c, r::binary>>, at, nl, text, s) when c in [?\s, ?\t, 0x0B, 0x0C],
    do: skip(r, at + 1, nl, text, s)

  defp skip(<<c, r::binary>>, at, _nl, text, s) when c in [?\n, ?\r],
    do: skip(r, at + 1, true, text, s)

  defp skip(<<"//", r::binary>>, at, _nl, text, s), do: line(r, at + 2, text, s)
  defp skip(<<"/*", r::binary>>, at, nl, text, s), do: comment(r, at + 2, nl, at, text, s)
  defp skip(<<"<!--", r::binary>>, at, _nl, text, true), do: line(r, at + 4, text, true)
  defp skip(<<"-->", r::binary>>, at, true, text, true), do: line(r, at + 3, text, true)

  defp skip(<<c, _::binary>> = r, at, nl, text, s) when c >= 0x80 do
    case r do
      <<cp::utf8, more::binary>> when cp in [0x2028, 0x2029] ->
        skip(more, at + 3, true, text, s)

      <<cp::utf8, more::binary>>
      when cp in [0x85, 0xA0, 0xFEFF, 0x1680, 0x202F, 0x205F, 0x3000] or cp in 0x2000..0x200A ->
        skip(more, at + utf8_size(cp), nl, text, s)

      <<_::utf8, _::binary>> ->
        name(r, at, nl)

      _ ->
        throw({:js, :unexpected_character, at, nil})
    end
  end

  defp skip(<<>>, at, nl, _text, _s), do: {:eof, nil, at, at, nl}
  defp skip(r, at, nl, text, _s), do: read(r, at, nl, text)

  # To the end of the line, which then is white space.
  defp line(<<c, _::binary>> = r, at, text, s) when c in [?\n, ?\r],
    do: skip(r, at, true, text, s)

  defp line(<<0xE2, 0x80, c, _::binary>> = r, at, text, s) when c in [0xA8, 0xA9],
    do: skip(r, at, true, text, s)

  defp line(<<_, r::binary>>, at, text, s), do: line(r, at + 1, text, s)
  defp line(<<>>, at, text, s), do: skip(<<>>, at, false, text, s)

  defp comment(<<"*/", r::binary>>, at, nl, _start, text, s), do: skip(r, at + 2, nl, text, s)

  defp comment(<<c, r::binary>>, at, _nl, start, text, s) when c in [?\n, ?\r],
    do: comment(r, at + 1, true, start, text, s)

  defp comment(<<0xE2, 0x80, c, r::binary>>, at, _nl, start, text, s) when c in [0xA8, 0xA9],
    do: comment(r, at + 3, true, start, text, s)

  defp comment(<<_, r::binary>>, at, nl, start, text, s),
    do: comment(r, at + 1, nl, start, text, s)

  defp comment(<<>>, _at, _nl, start, _text, _s),
    do: throw({:js, :unterminated_comment, start, nil})

  ## Tokens

  defp read(<<c, r::binary>> = all, at, nl, text) when is_start(c) do
    case word(r, 1) do
      {:simple, len} ->
        name = binary_part(text, at, len)
        type = if is_map_key(@keywords, name), do: :keyword, else: :name
        {type, name, at, at + len, nl}

      :other ->
        name(all, at, nl)
    end
  end

  defp read(<<q, r::binary>>, at, nl, text) when q in [?', ?"] do
    case plain(r, q, 0) do
      {:simple, len} ->
        {:string, binary_part(text, at + 1, len), at, at + len + 2, nl}

      :other ->
        {value, stop} = string(r, at + 1, q, at, [])
        {:string, value, at, stop, nl}
    end
  end

  defp read(<<c, _::binary>> = r, at, nl, text) when is_digit(c), do: number(r, at, nl, text)

  defp read(<<?., c, _::binary>> = r, at, nl, text) when is_digit(c),
    do: number(r, at, nl, text)

  defp read(<<?`, _::binary>>, at, nl, _text), do: {:template, nil, at, at + 1, nl}
  defp read(<<?\\, _::binary>> = r, at, nl, _text), do: name(r, at, nl)

  defp read(<<?#, c, _::binary>> = r, at, nl, _text)
       when is_start(c) or c == ?\\ or c >= 0x80 do
    <<_, r::binary>> = r
    {_, value, _, stop, _} = name(r, at + 1, nl)
    {:private, "#" <> value, at, stop, nl}
  end

  # `?.` is optional chaining unless a digit follows (`a?.5:b`).
  defp read(<<"?.", c, _::binary>>, at, nl, _text) when is_digit(c),
    do: {:punct, "?", at, at + 1, nl}

  for p <-
        ~w(... === !== **= <<= &&= ||= ??= => == != <= && || ?? ?. ++ -- += -= *= /= %= &= |= ^= << **) ++
          ~w({ } \( \) [ ] ; , < > + - * / % & | ^ ! ~ ? : = . @) do
    defp read(<<unquote(p), _::binary>>, at, nl, _text),
      do: {:punct, unquote(p), at, at + unquote(byte_size(p)), nl}
  end

  defp read(_, at, _nl, _text), do: throw({:js, :unexpected_character, at, nil})

  # The length of a name of ASCII letters without escapes.
  defp word(<<c, r::binary>>, n) when is_part(c), do: word(r, n + 1)
  defp word(<<c, _::binary>>, _n) when c == ?\\ or c >= 0x80, do: :other
  defp word(_, n), do: {:simple, n}

  # The length of a string without escapes.
  defp plain(<<q, _::binary>>, q, n), do: {:simple, n}
  defp plain(<<c, _::binary>>, _q, _n) when c in [?\\, ?\n, ?\r], do: :other
  defp plain(<<_, r::binary>>, q, n), do: plain(r, q, n + 1)
  defp plain(<<>>, _q, _n), do: :other

  # A name with letters beyond ASCII or escapes; with an escape, it is never a
  # reserved word.
  defp name(r, at, nl) do
    {name, stop} = name_part(r, at, [])
    if stop == at, do: throw({:js, :unexpected_character, at, nil})
    simple? = is_map_key(@keywords, name) and stop - at == byte_size(name)
    {if(simple?, do: :keyword, else: :name), name, at, stop, nl}
  end

  defp name_part(<<"\\u", r::binary>>, at, acc) do
    {cp, len} = unicode(r, at)
    name_part(rest(r, len), at + 2 + len, [code_point(cp) | acc])
  end

  defp name_part(<<c, r::binary>>, at, acc) when is_part(c),
    do: name_part(r, at + 1, [<<c>> | acc])

  defp name_part(<<cp::utf8, r::binary>>, at, acc)
       when cp >= 0x80 and
              cp not in [0x85, 0xA0, 0xFEFF, 0x1680, 0x202F, 0x205F, 0x3000, 0x2028, 0x2029] and
              cp not in 0x2000..0x200A,
       do: name_part(r, at + utf8_size(cp), [<<cp::utf8>> | acc])

  defp name_part(_, at, acc), do: {text(acc), at}

  ## Punctuators and text that the parser asks for

  @doc false
  # The operator that the `>` at `at` starts, and where it ends.
  @spec greater(binary(), non_neg_integer()) :: {String.t(), non_neg_integer()}
  def greater(text, at) do
    case rest(text, at) do
      <<">>>=", _::binary>> -> {">>>=", at + 4}
      <<">>>", _::binary>> -> {">>>", at + 3}
      <<">>=", _::binary>> -> {">>=", at + 3}
      <<">>", _::binary>> -> {">>", at + 2}
      <<">=", _::binary>> -> {">=", at + 2}
      _ -> {">", at + 1}
    end
  end

  @doc false
  # The regular expression at `at`, as `{pattern, flags}`, and where it ends.
  @spec regex(binary(), non_neg_integer()) :: {{String.t(), String.t()}, non_neg_integer()}
  def regex(text, at) do
    stop = pattern(rest(text, at + 1), at + 1, at, false)
    {flags, flags_end} = name_part(rest(text, stop + 1), stop + 1, [])
    {{binary_part(text, at + 1, stop - at - 1), flags}, flags_end}
  end

  # Where the closing `/` is: not escaped, not in a class.
  defp pattern(<<"/", _::binary>>, at, _start, false), do: at
  defp pattern(<<"[", r::binary>>, at, start, _), do: pattern(r, at + 1, start, true)
  defp pattern(<<"]", r::binary>>, at, start, _), do: pattern(r, at + 1, start, false)

  defp pattern(<<"\\", c, r::binary>>, at, start, class?) when c not in [?\n, ?\r],
    do: pattern(r, at + 2, start, class?)

  defp pattern(<<c, _::binary>>, _at, start, _) when c in [?\n, ?\r],
    do: throw({:js, :unterminated_regex, start, nil})

  defp pattern(<<_, r::binary>>, at, start, class?), do: pattern(r, at + 1, start, class?)
  defp pattern(<<>>, _at, start, _), do: throw({:js, :unterminated_regex, start, nil})

  @doc false
  # The text of a template literal from `at` up to a substitution (`:open`)
  # or its end (`:close`), and where what follows starts. An escape that is
  # none makes the text `nil`, which only a tagged template may have.
  @spec template(binary(), non_neg_integer(), non_neg_integer()) ::
          {String.t() | nil, :open | :close, non_neg_integer()}
  def template(text, at, start), do: chunk(rest(text, at), at, start, [])

  defp chunk(<<"`", _::binary>>, at, _start, acc), do: {cooked(acc), :close, at + 1}
  defp chunk(<<"${", _::binary>>, at, _start, acc), do: {cooked(acc), :open, at + 2}

  defp chunk(<<"\\", r::binary>>, at, start, acc) do
    {piece, len} =
      try do
        escape(r, start)
      catch
        {:js, :invalid_escape, _, _} -> {:invalid, 1}
      end

    chunk(rest(r, len), at + 1 + len, start, [piece | acc])
  end

  defp chunk(<<"\r\n", r::binary>>, at, start, acc), do: chunk(r, at + 2, start, ["\n" | acc])
  defp chunk(<<"\r", r::binary>>, at, start, acc), do: chunk(r, at + 1, start, ["\n" | acc])
  defp chunk(<<c, r::binary>>, at, start, acc), do: chunk(r, at + 1, start, [<<c>> | acc])
  defp chunk(<<>>, _at, start, _acc), do: throw({:js, :unterminated_template, start, nil})

  defp cooked(acc), do: if(:invalid in acc, do: nil, else: text(acc))

  @doc false
  # The text between JSX tags from `at`, and where it ends.
  @spec jsx_text(binary(), non_neg_integer()) :: {String.t(), non_neg_integer()}
  def jsx_text(text, at) do
    stop = until(rest(text, at), at, [?<, ?{])
    {binary_part(text, at, stop - at), stop}
  end

  @doc false
  # The name of a JSX tag or attribute, which may have `-`, at the start of a name token.
  @spec jsx_name(binary(), non_neg_integer()) :: {String.t(), non_neg_integer()}
  def jsx_name(text, at) do
    {_, stop} = dashed(rest(text, at), at)
    {binary_part(text, at, stop - at), stop}
  end

  defp dashed(r, at) do
    case name_part(r, at, []) do
      {name, stop} ->
        case rest(r, stop - at) do
          <<"-", more::binary>> -> dashed(more, stop + 1)
          _ -> {name, stop}
        end
    end
  end

  @doc false
  # The string of a JSX attribute, which has no escapes and may have line breaks.
  @spec jsx_string(binary(), non_neg_integer()) :: {String.t(), non_neg_integer()}
  def jsx_string(text, at) do
    stop = until(rest(text, at + 1), at + 1, [:binary.at(text, at)])
    if stop == byte_size(text), do: throw({:js, :unterminated_string, at, nil})
    {binary_part(text, at + 1, stop - at - 1), stop + 1}
  end

  defp until(<<c, r::binary>>, at, stops),
    do: if(c in stops, do: at, else: until(r, at + 1, stops))

  defp until(<<>>, at, _stops), do: at

  ## Strings

  defp string(<<q, _::binary>>, at, q, _start, acc), do: {text(acc), at + 1}

  defp string(<<c, _::binary>>, _at, _q, start, _acc) when c in [?\n, ?\r],
    do: throw({:js, :unterminated_string, start, nil})

  defp string(<<"\\", r::binary>>, at, q, start, acc) do
    {piece, len} = escape(r, start)
    string(rest(r, len), at + 1 + len, q, start, [piece | acc])
  end

  defp string(<<c, r::binary>>, at, q, start, acc),
    do: string(r, at + 1, q, start, [<<c>> | acc])

  defp string(<<>>, _at, _q, start, _acc), do: throw({:js, :unterminated_string, start, nil})

  # An escape after `\`: its text and the bytes it takes after the `\`.
  defp escape(<<"\r\n", _::binary>>, _start), do: {"", 2}
  defp escape(<<c, _::binary>>, _start) when c in [?\n, ?\r], do: {"", 1}
  defp escape(<<0xE2, 0x80, c, _::binary>>, _start) when c in [0xA8, 0xA9], do: {"", 3}

  for {c, text} <- [{?n, "\n"}, {?t, "\t"}, {?r, "\r"}, {?b, "\b"}, {?f, "\f"}, {?v, "\v"}] do
    defp escape(<<unquote(c), _::binary>>, _start), do: {unquote(text), 1}
  end

  defp escape(<<"x", a, b, _::binary>>, _start) when is_hex(a) and is_hex(b),
    do: {code_point(String.to_integer(<<a, b>>, 16)), 3}

  defp escape(<<"x", _::binary>>, start), do: throw({:js, :invalid_escape, start, nil})

  # A character beyond the 16 bits of `\uXXXX` is written as a pair.
  defp escape(<<"u", a, b, c, d, "\\u", e, f, g, h, _::binary>>, _start)
       when a in ~c"dD" and b in ~c"89abAB" and is_hex(c) and is_hex(d) and
              e in ~c"dD" and f in ~c"cdefCDEF" and is_hex(g) and is_hex(h) do
    high = String.to_integer(<<a, b, c, d>>, 16) - 0xD800
    low = String.to_integer(<<e, f, g, h>>, 16) - 0xDC00
    {<<0x10000 + high * 0x400 + low::utf8>>, 11}
  end

  defp escape(<<"u", r::binary>>, start) do
    {cp, len} = unicode(r, start)
    {code_point(cp), len + 1}
  end

  # The octal escapes of old scripts, `\0` among them.
  defp escape(<<a, b, c, _::binary>>, _start)
       when a in ?0..?3 and b in ?0..?7 and c in ?0..?7,
       do: {<<String.to_integer(<<a, b, c>>, 8)::utf8>>, 3}

  defp escape(<<a, b, _::binary>>, _start) when a in ?0..?7 and b in ?0..?7,
    do: {<<String.to_integer(<<a, b>>, 8)::utf8>>, 2}

  defp escape(<<a, _::binary>>, _start) when a in ?0..?7, do: {<<a - ?0>>, 1}
  defp escape(<<c::utf8, _::binary>>, _start), do: {<<c::utf8>>, utf8_size(c)}
  defp escape(<<c, _::binary>>, _start), do: {<<c>>, 1}
  defp escape(<<>>, start), do: throw({:js, :unterminated_string, start, nil})

  # `XXXX` or `{X…}` after `\u`: the code point and its bytes.
  defp unicode(<<"{", r::binary>>, start) do
    digits = hex_digits(r, 0)

    with true <- digits > 0 and match?(<<"}", _::binary>>, rest(r, digits)),
         cp when cp <= 0x10FFFF <- String.to_integer(binary_part(r, 0, digits), 16) do
      {cp, digits + 2}
    else
      _ -> throw({:js, :invalid_escape, start, nil})
    end
  end

  defp unicode(<<a, b, c, d, _::binary>>, _start)
       when is_hex(a) and is_hex(b) and is_hex(c) and is_hex(d),
       do: {String.to_integer(<<a, b, c, d>>, 16), 4}

  defp unicode(_, start), do: throw({:js, :invalid_escape, start, nil})

  # At most 1000, so that the number stays small however long the input is.
  defp hex_digits(<<c, r::binary>>, n) when is_hex(c) and n < 1000, do: hex_digits(r, n + 1)
  defp hex_digits(_, n), do: n

  # Lone surrogates have no UTF-8 form; they become U+FFFD.
  defp code_point(cp) when cp in 0xD800..0xDFFF, do: <<0xFFFD::utf8>>
  defp code_point(cp), do: <<cp::utf8>>

  ## Numbers

  defp number(r, at, nl, text) do
    len = number(r)

    case rest(r, len) do
      <<c, _::binary>> when is_part(c) or c == ?\\ -> throw({:js, :invalid_number, at, nil})
      _ -> {:number, binary_part(text, at, len), at, at + len, nl}
    end
  end

  defp number(<<"0", x, r::binary>>) when x in ~c"xXoObB" do
    case digits(r, 0, if(x in ~c"xX", do: :hex, else: :decimal)) do
      0 -> 1
      n -> big(rest(r, n), n + 2)
    end
  end

  defp number(r) do
    int = digits(r, 0, :decimal)

    case rest(r, int) do
      <<"n", _::binary>> -> int + 1
      <<".", more::binary>> = fraction -> fraction(r, int, more, fraction)
      more -> exponent(more, int)
    end
  end

  # An octal number of old scripts (`017`) has no fraction, so a `.` after it
  # reads a property.
  defp fraction(<<"0", c, _::binary>> = r, int, more, fraction) when is_digit(c) do
    if r |> binary_part(0, int) |> String.match?(~r/[89]/),
      do: fraction(nil, int, more, fraction),
      else: int
  end

  defp fraction(_, int, more, _) do
    n = digits(more, 0, :decimal)
    exponent(rest(more, n), int + 1 + n)
  end

  defp exponent(<<e, s, d, r::binary>>, n) when e in ~c"eE" and s in ~c"+-" and is_digit(d),
    do: n + 3 + digits(r, 0, :decimal)

  defp exponent(<<e, d, r::binary>>, n) when e in ~c"eE" and is_digit(d),
    do: n + 2 + digits(r, 0, :decimal)

  defp exponent(_, n), do: n

  defp big(<<"n", _::binary>>, n), do: n + 1
  defp big(_, n), do: n

  defp digits(<<c, r::binary>>, n, base) when is_digit(c) or c == ?_, do: digits(r, n + 1, base)
  defp digits(<<c, r::binary>>, n, :hex) when is_hex(c), do: digits(r, n + 1, :hex)
  defp digits(_, n, _base), do: n

  ## Helpers

  defp rest(text, at), do: binary_part(text, at, byte_size(text) - at)
  defp text(acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()

  defp utf8_size(cp) when cp < 0x80, do: 1
  defp utf8_size(cp) when cp < 0x800, do: 2
  defp utf8_size(cp) when cp < 0x10000, do: 3
  defp utf8_size(_cp), do: 4
end
