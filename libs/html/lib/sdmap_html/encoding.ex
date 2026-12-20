# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Encoding do
  @moduledoc """
  Character encodings of HTML documents: which one a document uses, and
  reading it one character at a time.

  The encoding is determined as the WHATWG HTML standard describes it, in
  this order:

    1. a byte order mark (UTF-8, UTF-16LE, UTF-16BE);
    2. the encoding the caller knows from the transport, such as a
       `Content-Type` header or a configuration (option `:encoding`);
    3. a `<meta charset>` or `<meta http-equiv="content-type">` in the
       first 1024 bytes (`prescan/1`);
    4. the default (option `:default_encoding`, `"utf-8"`), never one that
       depends on the locale of the machine.

  Supported are `utf-8`, `windows-1252` (also for the labels `latin1`,
  `iso-8859-1` and `us-ascii`, as in the standard), `iso-8859-15`,
  `utf-16le` and `utf-16be`. A document read with an unsupported encoding
  is read as UTF-8.

  `next/2` reads one character from the original bytes and says how many
  bytes it took, so that positions in the tree are byte offsets of the
  original file, whatever its encoding. A byte sequence that is not valid
  in the encoding becomes U+FFFD.
  """

  @typedoc "The name of a supported encoding, as the WHATWG Encoding standard names it."
  @type name :: String.t()

  @typedoc "How the encoding of a document was determined."
  @type source :: :bom | :transport | :meta | :default

  @utf8 ~w(unicode-1-1-utf-8 unicode11utf8 unicode20utf8 utf-8 utf8 x-unicode20utf8)
  @windows_1252 ~w(ansi_x3.4-1968 ascii cp1252 cp819 csisolatin1 ibm819 iso-8859-1 iso-ir-100
                   iso8859-1 iso88591 iso_8859-1 iso_8859-1:1987 l1 latin1 us-ascii windows-1252
                   x-cp1252)
  @iso_8859_15 ~w(csisolatin9 iso-8859-15 iso8859-15 iso885915 iso_8859-15 l9)
  @utf16le ~w(csunicode iso-10646-ucs-2 ucs-2 unicode unicodefeff utf-16 utf-16le)
  @utf16be ~w(unicodefffe utf-16be)

  @labels Map.new(
            Enum.map(@utf8, &{&1, "utf-8"}) ++
              Enum.map(@windows_1252, &{&1, "windows-1252"}) ++
              Enum.map(@iso_8859_15, &{&1, "iso-8859-15"}) ++
              Enum.map(@utf16le, &{&1, "utf-16le"}) ++
              Enum.map(@utf16be, &{&1, "utf-16be"}) ++
              [{"x-user-defined", "windows-1252"}]
          )

  # windows-1252 bytes 0x80..0x9F; the others are the same as in Latin-1.
  @cp1252 {0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160,
           0x2039, 0x0152, 0x8D, 0x017D, 0x8F, 0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022,
           0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178}

  @iso_8859_15_diff %{
    0xA4 => 0x20AC,
    0xA6 => 0x0160,
    0xA8 => 0x0161,
    0xB4 => 0x017D,
    0xB8 => 0x017E,
    0xBC => 0x0152,
    0xBD => 0x0153,
    0xBE => 0x0178
  }

  @doc """
  The encoding a label stands for, such as `"utf-8"` for `" UTF8 "`, or
  `:error` for a label of an encoding that is not supported. Labels are
  compared without surrounding whitespace and case.
  """
  @spec label(String.t()) :: {:ok, name()} | :error
  def label(label) when is_binary(label) do
    key = label |> trim() |> ascii_downcase()
    Map.fetch(@labels, key)
  end

  defp trim(s), do: s |> trim_leading() |> String.reverse() |> trim_leading() |> String.reverse()

  defp trim_leading(<<c, rest::binary>>) when c in [?\t, ?\n, ?\f, ?\r, ?\s],
    do: trim_leading(rest)

  defp trim_leading(s), do: s

  @doc """
  The windows-1252 character of a byte between 0x80 and 0x9F, which the
  standard also uses for numeric character references in that range.
  """
  @spec windows_1252(0x80..0x9F) :: non_neg_integer()
  def windows_1252(byte) when byte in 0x80..0x9F, do: elem(@cp1252, byte - 0x80)

  @doc """
  Determines the encoding of `bytes`. Returns the encoding, how it was
  determined, the length of the byte order mark to skip, and the label
  that was found but is not supported, if any.

  `transport` is a label the caller knows from outside the document, or
  `nil`; `default` is the encoding to use when nothing else says one.
  """
  @spec sniff(binary(), String.t() | nil, name()) ::
          {name(), source(), non_neg_integer(), unsupported :: String.t() | nil}
  def sniff(<<0xEF, 0xBB, 0xBF, _::binary>>, _, _), do: {"utf-8", :bom, 3, nil}
  def sniff(<<0xFE, 0xFF, _::binary>>, _, _), do: {"utf-16be", :bom, 2, nil}
  def sniff(<<0xFF, 0xFE, _::binary>>, _, _), do: {"utf-16le", :bom, 2, nil}

  def sniff(bytes, transport, default) do
    case transport && label(transport) do
      {:ok, name} ->
        {name, :transport, 0, nil}

      :error ->
        {default, :default, 0, transport}

      nil ->
        case prescan(bytes) do
          nil -> {default, :default, 0, nil}
          {:ok, name} -> {name, :meta, 0, nil}
          {:unsupported, found} -> {default, :default, 0, found}
        end
    end
  end

  @doc """
  Looks for the encoding a `<meta>` element declares in the first 1024
  bytes, as the prescan of the standard does: comments, other tags and
  `<!`/`<?`/`</` constructs are skipped. A declared UTF-16 is read as
  UTF-8, as the standard says (the bytes being ASCII-compatible), and
  `x-user-defined` as windows-1252. Returns `nil` if there is none, or
  `{:unsupported, label}` for an encoding that is not supported.
  """
  @spec prescan(binary()) :: {:ok, name()} | {:unsupported, String.t()} | nil
  def prescan(bytes) do
    bytes |> binary_part(0, min(byte_size(bytes), 1024)) |> scan()
  end

  defp scan(<<"<!--", rest::binary>>) do
    case :binary.split(rest, "-->") do
      [_, after_comment] -> scan(after_comment)
      [_] -> nil
    end
  end

  defp scan(<<"<", m, e, t, a, c, rest::binary>>)
       when m in ~c"mM" and e in ~c"eE" and t in ~c"tT" and a in ~c"aA" and
              c in [?\t, ?\n, ?\f, ?\r, ?\s, ?/] do
    {attributes, rest} = meta_attributes(rest, [])

    case meta_charset(attributes) do
      nil -> scan(rest)
      found -> found
    end
  end

  defp scan(<<"<", c, rest::binary>>) when c in ?a..?z or c in ?A..?Z or c == ?/ do
    skip_tag(rest)
  end

  defp scan(<<"<", c, rest::binary>>) when c in [?!, ??] do
    case :binary.split(rest, ">") do
      [_, after_tag] -> scan(after_tag)
      [_] -> nil
    end
  end

  defp scan(<<_, rest::binary>>), do: scan(rest)
  defp scan(<<>>), do: nil

  defp skip_tag(bytes) do
    {_, rest} = meta_attributes(bytes, [])
    scan(rest)
  end

  # Reads the attributes of a tag in the prescan, up to and including `>`.
  defp meta_attributes(bytes, acc) do
    case prescan_attribute(skip_space_slash(bytes)) do
      {:done, rest} -> {Enum.reverse(acc), rest}
      {name, value, rest} -> meta_attributes(rest, [{name, value} | acc])
    end
  end

  defp skip_space_slash(<<c, rest::binary>>) when c in [?\t, ?\n, ?\f, ?\r, ?\s, ?/],
    do: skip_space_slash(rest)

  defp skip_space_slash(bytes), do: bytes

  defp prescan_attribute(<<">", rest::binary>>), do: {:done, rest}
  defp prescan_attribute(<<>>), do: {:done, <<>>}

  defp prescan_attribute(bytes) do
    {name, rest} = take_name(bytes, [])

    case skip_space(rest) do
      <<"=", rest::binary>> ->
        {value, rest} = take_value(skip_space(rest))
        {name, value, rest}

      rest ->
        {name, "", rest}
    end
  end

  defp take_name(<<c, rest::binary>>, acc)
       when c not in [?\t, ?\n, ?\f, ?\r, ?\s, ?/, ?>, ?=] or acc == [],
       do: take_name(rest, [ascii_lower(c) | acc])

  defp take_name(rest, acc), do: {acc |> Enum.reverse() |> IO.iodata_to_binary(), rest}

  defp take_value(<<q, rest::binary>>) when q in [?", ?'] do
    case :binary.split(rest, <<q>>) do
      [value, rest] -> {ascii_downcase(value), rest}
      [value] -> {ascii_downcase(value), <<>>}
    end
  end

  defp take_value(bytes), do: take_unquoted(bytes, [])

  defp take_unquoted(<<c, rest::binary>>, acc) when c not in [?\t, ?\n, ?\f, ?\r, ?\s, ?>],
    do: take_unquoted(rest, [ascii_lower(c) | acc])

  defp take_unquoted(rest, acc), do: {acc |> Enum.reverse() |> IO.iodata_to_binary(), rest}

  defp skip_space(<<c, rest::binary>>) when c in [?\t, ?\n, ?\f, ?\r, ?\s], do: skip_space(rest)
  defp skip_space(bytes), do: bytes

  defp meta_charset(attributes) do
    attributes = Enum.uniq_by(attributes, &elem(&1, 0))
    charset = List.keyfind(attributes, "charset", 0)
    equiv = List.keyfind(attributes, "http-equiv", 0)
    content = List.keyfind(attributes, "content", 0)

    cond do
      charset -> resolve(elem(charset, 1))
      equiv && elem(equiv, 1) == "content-type" && content -> content_charset(elem(content, 1))
      true -> nil
    end
  end

  # The charset parameter of a Content-Type value, as the standard's
  # "algorithm for extracting a character encoding from a meta element".
  defp content_charset(content) do
    case :binary.split(content, "charset") do
      [_, rest] ->
        case skip_space(rest) do
          <<"=", rest::binary>> -> rest |> skip_space() |> charset_value() |> resolve()
          _ -> nil
        end

      [_] ->
        nil
    end
  end

  defp charset_value(<<q, rest::binary>>) when q in [?", ?'] do
    case :binary.split(rest, <<q>>) do
      [value, _] -> value
      [_] -> ""
    end
  end

  defp charset_value(bytes) do
    bytes |> :binary.split([";", " ", "\t", "\n", "\f", "\r"]) |> hd()
  end

  defp resolve(""), do: nil

  defp resolve(value) do
    case label(value) do
      {:ok, "utf-16" <> _} -> {:ok, "utf-8"}
      {:ok, name} -> {:ok, name}
      :error -> {:unsupported, value}
    end
  end

  @doc """
  Reads the next character of `bytes` in `encoding`. Returns the code
  point, the number of bytes it took and the rest; `:invalid` for a byte
  sequence that is not valid in the encoding (the reader replaces it with
  U+FFFD); or `:eof`.
  """
  @spec next(name(), binary()) ::
          {non_neg_integer() | :invalid, pos_integer(), binary()} | :eof
  def next(_, <<>>), do: :eof

  def next("utf-8", <<c::utf8, rest::binary>>), do: {c, utf8_width(c), rest}
  def next("utf-8", <<_, rest::binary>>), do: {:invalid, 1, rest}

  def next("windows-1252", <<b, rest::binary>>) when b in 0x80..0x9F,
    do: {elem(@cp1252, b - 0x80), 1, rest}

  def next("windows-1252", <<b, rest::binary>>), do: {b, 1, rest}

  def next("iso-8859-15", <<b, rest::binary>>), do: {Map.get(@iso_8859_15_diff, b, b), 1, rest}

  def next("utf-16le", <<c::utf16-little, rest::binary>>), do: {c, utf16_width(c), rest}
  def next("utf-16le", <<_, _, rest::binary>>), do: {:invalid, 2, rest}
  def next("utf-16le", <<_>>), do: {:invalid, 1, <<>>}

  def next("utf-16be", <<c::utf16-big, rest::binary>>), do: {c, utf16_width(c), rest}
  def next("utf-16be", <<_, _, rest::binary>>), do: {:invalid, 2, rest}
  def next("utf-16be", <<_>>), do: {:invalid, 1, <<>>}

  defp utf8_width(c) when c < 0x80, do: 1
  defp utf8_width(c) when c < 0x800, do: 2
  defp utf8_width(c) when c < 0x10000, do: 3
  defp utf8_width(_), do: 4

  defp utf16_width(c) when c < 0x10000, do: 2
  defp utf16_width(_), do: 4

  @doc false
  @spec ascii_downcase(binary()) :: binary()
  def ascii_downcase(bin), do: for(<<c <- bin>>, into: <<>>, do: <<ascii_lower(c)>>)

  defp ascii_lower(c) when c in ?A..?Z, do: c + 32
  defp ascii_lower(c), do: c
end
