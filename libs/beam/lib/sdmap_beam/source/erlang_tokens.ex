# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Source.ErlangTokens do
  @moduledoc """
  The tokens of an Erlang source file, as `:erl_scan` gives them, but with
  the names of atoms and variables as text, so that no atom is created
  from them. Erlang's own grammar (`:erl_parse`) reads such tokens.

  Only the names that the grammar itself looks for, such as `record` and
  `spec`, are atoms; they are a fixed list. Every other atom is a
  `{:atom, line, text}`, every variable a `{:var, line, text}` (but for
  `_`), and every string, with its escapes resolved, a
  `{:string, line, text}`. A character, which no reader needs, is a
  `{:char, line, 0}`.
  """

  @typedoc "A token: its category or its text, its line, and its value if it has one."
  @type token :: {atom(), pos_integer()} | {atom(), pos_integer(), term()}

  @typedoc "A comment: its line, and its text without the leading `%`."
  @type comment :: {pos_integer(), String.t()}

  @reserved ~w(after and andalso band begin bnot bor bsl bsr bxor case catch cond div end else
               fun if not of or orelse receive rem try when xor)
  @words Map.new(@reserved -- ["else"], &{&1, String.to_atom(&1)})

  # The atoms that the grammar compares with.
  @known Map.new(
           ~w(module moduledoc doc export export_type import record file spec callback type opaque
              nominal behaviour behavior optional_callbacks deprecated include include_lib define
              undef ifdef ifndef if elif else endif compile feature import_record export_record),
           &{&1, String.to_atom(&1)}
         )

  # Longest first, so that `=:=` is not read as `=`.
  @punctuation ~w(<:= <:- &&& =:= =/= ... :: := || |= ++ -- -> <- => == /= =< >= << >> <= ..
                  && ?= ! # $ ( \) * + , - . / : ; < = > ? @ [ ] { | } ~ & ^)
               |> Enum.uniq()
               |> Enum.sort_by(&{-byte_size(&1), &1})

  defguardp lower(c) when c in ?a..?z or c in 0xDF..0xF6 or c in 0xF8..0xFF
  defguardp upper(c) when c in ?A..?Z or c == ?_ or c in 0xC0..0xD6 or c in 0xD8..0xDE
  defguardp digit(c) when c in ?0..?9
  defguardp word(c) when lower(c) or upper(c) or digit(c) or c == ?@
  defguardp blank(c) when c in 0..32 or c in 0x80..0xA0

  @doc """
  The tokens of a text and its comments, both in order. A form ends with a
  token `:dot`.

      iex> {:ok, tokens, comments} = SdmapBeam.Source.ErlangTokens.read("%% Adds.\\nadd(A, 'B c') -> A.")
      iex> tokens
      [
        {:atom, 2, "add"}, {:"(", 2}, {:var, 2, "A"}, {:",", 2}, {:atom, 2, "B c"}, {:")", 2},
        {:->, 2}, {:var, 2, "A"}, {:dot, 2}
      ]
      iex> comments
      [{1, " Adds."}]
      iex> SdmapBeam.Source.ErlangTokens.read("f() -> \\"open")
      {:error, {1, :open_text}}
  """
  @spec read(String.t()) ::
          {:ok, [token()], [comment()]}
          | {:error, {pos_integer(), :open_text | :unknown_character}}
  def read(text), do: scan(text, 1, [], [])

  defp scan("", _line, tokens, comments),
    do: {:ok, Enum.reverse(tokens), Enum.reverse(comments)}

  defp scan("\n" <> rest, line, tokens, comments), do: scan(rest, line + 1, tokens, comments)

  defp scan(<<c::utf8, rest::binary>>, line, tokens, comments) when blank(c),
    do: scan(rest, line, tokens, comments)

  defp scan("%" <> rest, line, tokens, comments) do
    {comment, rest} = until_line_end(rest)
    scan(rest, line, tokens, [{line, String.trim_leading(comment, "%")} | comments])
  end

  # A dot ends a form if white space, a comment or the end follows.
  defp scan(".", line, tokens, comments), do: scan("", line, [{:dot, line} | tokens], comments)

  defp scan(<<".", c::utf8, _::binary>> = text, line, tokens, comments)
       when blank(c) or c == ?% do
    "." <> rest = text
    scan(rest, line, [{:dot, line} | tokens], comments)
  end

  defp scan(~s(""") <> rest = text, line, tokens, comments) do
    {quotes, rest} = quotes(rest, 3)

    case block(rest, quotes) do
      {:ok, text, rest, lines} ->
        scan(rest, line + lines, [{:string, line, text} | tokens], comments)

      :open ->
        {:error, {line, :open_text}}

      # Older sources may have empty strings one after another.
      :none ->
        {_empty, rest} = :erlang.split_binary(text, quotes - rem(quotes, 2))
        scan(rest, line, [{:string, line, ""} | tokens], comments)
    end
  end

  defp scan("\"" <> rest, line, tokens, comments),
    do: quoted(rest, ?", true, line, tokens, comments, &{:string, line, &1})

  defp scan("'" <> rest, line, tokens, comments),
    do: quoted(rest, ?', true, line, tokens, comments, &atom(&1, line))

  defp scan("~" <> rest, line, tokens, comments) do
    {kind, rest} = take_word(rest)

    case rest do
      ~s(""") <> _ ->
        scan(rest, line, tokens, comments)

      <<c::utf8, rest::binary>> when c in ~c"([{</|\"'`#" ->
        raw? = kind in ["", "B", "S"] and kind != ""
        quoted(rest, closing(c), not raw?, line, tokens, comments, &{:string, line, &1})

      _ ->
        scan(rest, line, [{:"~", line} | tokens], comments)
    end
  end

  defp scan("$\\" <> rest, line, tokens, comments) do
    {_char, rest, lines} = escape(rest)
    scan(rest, line + lines, [{:char, line, 0} | tokens], comments)
  end

  defp scan(<<"$", c::utf8, rest::binary>>, line, tokens, comments) do
    lines = if c == ?\n, do: 1, else: 0
    scan(rest, line + lines, [{:char, line, 0} | tokens], comments)
  end

  defp scan(<<c::utf8, _::binary>> = text, line, tokens, comments) when lower(c) do
    {word, rest} = take_word(text)

    token =
      case @words do
        %{^word => reserved} -> {reserved, line}
        _ -> atom(word, line)
      end

    scan(rest, line, [token | tokens], comments)
  end

  defp scan(<<c::utf8, _::binary>> = text, line, tokens, comments) when upper(c) do
    {word, rest} = take_word(text)
    scan(rest, line, [{:var, line, if(word == "_", do: :_, else: word)} | tokens], comments)
  end

  defp scan(<<c, _::binary>> = text, line, tokens, comments) when digit(c) do
    {number, rest} = number(text)
    scan(rest, line, [number |> put_elem(1, line) | tokens], comments)
  end

  for text <- @punctuation do
    defp scan(unquote(text) <> rest, line, tokens, comments),
      do: scan(rest, line, [{unquote(String.to_atom(text)), line} | tokens], comments)
  end

  defp scan(_text, line, _tokens, _comments), do: {:error, {line, :unknown_character}}

  defp atom(text, line), do: {:atom, line, Map.get(@known, text, text)}

  defp quoted(rest, close, escapes?, line, tokens, comments, token) do
    case text(rest, close, escapes?, [], 0) do
      {:ok, text, rest, lines} -> scan(rest, line + lines, [token.(text) | tokens], comments)
      :open -> {:error, {line, :open_text}}
    end
  end

  # A text up to `close`, and the number of its line ends.
  defp text("", _close, _escapes?, _acc, _lines), do: :open

  defp text(<<c::utf8, rest::binary>>, c, _escapes?, acc, lines),
    do: {:ok, acc |> Enum.reverse() |> List.to_string(), rest, lines}

  defp text("\\" <> rest, close, true, acc, lines) do
    {char, rest, more} = escape(rest)
    text(rest, close, true, [char | acc], lines + more)
  end

  defp text(<<c::utf8, rest::binary>>, close, escapes?, acc, lines),
    do: text(rest, close, escapes?, [c | acc], if(c == ?\n, do: lines + 1, else: lines))

  @escapes %{?n => ?\n, ?r => ?\r, ?t => ?\t, ?v => ?\v, ?b => ?\b, ?f => ?\f}
           |> Map.merge(%{?e => 27, ?s => 32, ?d => 127})

  # The character after a `\`, the rest and the number of line ends read.
  defp escape("x{" <> rest) do
    case Integer.parse(rest, 16) do
      {char, "}" <> rest} -> {valid(char), rest, 0}
      _ -> {??, rest, 0}
    end
  end

  defp escape(<<"x", hex::binary-size(2), rest::binary>>) do
    case Integer.parse(hex, 16) do
      {char, ""} -> {char, rest, 0}
      _ -> {?x, hex <> rest, 0}
    end
  end

  defp escape("^?" <> rest), do: {127, rest, 0}
  defp escape("^" <> <<c::utf8, rest::binary>>), do: {rem(c, 32), rest, 0}

  defp escape(<<c, _::binary>> = text) when c in ?0..?7 do
    octal = text |> binary_part(0, min(3, byte_size(text))) |> octal()

    {String.to_integer(octal, 8),
     binary_part(text, byte_size(octal), byte_size(text) - byte_size(octal)), 0}
  end

  defp escape(<<c::utf8, rest::binary>>),
    do: {Map.get(@escapes, c, c), rest, if(c == ?\n, do: 1, else: 0)}

  defp escape(rest), do: {?\\, rest, 0}

  defp octal(<<c, rest::binary>>) when c in ?0..?7, do: <<c>> <> octal(rest)
  defp octal(_rest), do: ""

  defp valid(char) when char in 0..0xD7FF or char in 0xE000..0x10FFFF, do: char
  defp valid(_char), do: ??

  defp closing(?(), do: ?)
  defp closing(?[), do: ?]
  defp closing(?{), do: ?}
  defp closing(?<), do: ?>
  defp closing(c), do: c

  defp quotes("\"" <> rest, n), do: quotes(rest, n + 1)
  defp quotes(rest, n), do: {n, rest}

  # A text between lines of `quotes` quotation marks, without the
  # indentation of the closing one.
  defp block(rest, quotes) do
    with {opening, "\n" <> body} <- until_line_end(rest),
         "" <- String.trim(opening),
         {:ok, lines, indent, rest} <- block_lines(body, String.duplicate("\"", quotes), []) do
      text = lines |> Enum.reverse() |> Enum.map_join("\n", &unindent(&1, indent))
      {:ok, text, rest, length(lines) + 1}
    else
      :open -> :open
      _ -> :none
    end
  end

  defp block_lines("", _close, _lines), do: :open

  defp block_lines(body, close, lines) do
    {line, rest} = until_line_end(body)
    trimmed = String.trim_leading(line)

    if String.starts_with?(trimmed, close) do
      indent = byte_size(line) - byte_size(trimmed)
      skip = indent + byte_size(close)
      {:ok, lines, indent, binary_part(body, skip, byte_size(body) - skip)}
    else
      case rest do
        "\n" <> rest -> block_lines(rest, close, [String.trim_trailing(line, "\r") | lines])
        "" -> :open
      end
    end
  end

  defp unindent(line, indent) when byte_size(line) >= indent do
    {start, rest} = :erlang.split_binary(line, indent)
    if String.trim(start) == "", do: rest, else: line
  end

  defp unindent(line, _indent), do: String.trim_leading(line)

  defp until_line_end(text) do
    case :binary.match(text, "\n") do
      {at, 1} -> :erlang.split_binary(text, at)
      :nomatch -> {text, ""}
    end
  end

  defp take_word(text), do: :erlang.split_binary(text, word_size(text, 0))

  defp word_size(<<c::utf8, rest::binary>>, n) when word(c),
    do: word_size(rest, n + byte_size(<<c::utf8>>))

  defp word_size(_text, n), do: n

  # A number: its value matters only for an integer, and no declaration has
  # one with many digits.
  @number ~r/\A(?:(\d[\d_]*\.\d[\d_]*(?:[eE][+-]?\d+)?)|(\d[\d_]*)#([0-9a-zA-Z_]+)(\.[0-9a-zA-Z_]+(?:#[eE][+-]?\d+)?)?|(\d[\d_]*))/

  defp number(text) do
    [all | parts] = Regex.run(@number, binary_part(text, 0, min(byte_size(text), 1_000)))
    rest = binary_part(text, byte_size(all), byte_size(text) - byte_size(all))

    case parts do
      ["", "", "", "", digits] -> {{:integer, 0, integer(digits, 10)}, rest}
      ["", base, digits] -> {{:integer, 0, integer(digits, integer(base, 10))}, rest}
      _ -> {{:float, 0, 0.0}, rest}
    end
  end

  defp integer(digits, base) when base in 2..36 do
    case digits |> String.replace("_", "") |> Integer.parse(base) do
      {value, _} -> value
      :error -> 0
    end
  end

  defp integer(_digits, _base), do: 0
end
