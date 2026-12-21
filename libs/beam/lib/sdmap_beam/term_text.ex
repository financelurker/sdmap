# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.TermText do
  @moduledoc """
  Reads Erlang terms written as text, each ending with a full stop, as in
  the `.app` file of an application and the `.rel` file of a release.

  The result uses the representation of `SdmapBeam.Term`; a string is a
  list of code points, as in Erlang. The syntax is the part of Erlang's
  that such files use: atoms (also quoted), strings, characters
  (`$a`), integers (also `16#ff` and with `_`), floats, tuples, lists
  (also `[H | T]`), maps (`\#{k => v}`) and binaries of integers and
  strings (`<<"text">>`), with `%` comments. Anything else, such as a
  variable or an expression, is an error; nothing is evaluated and no
  atom is created. Input larger than #{div(1024 * 1024, 1024)} KiB and
  nesting deeper than #{64} levels are refused.
  """

  @max_size 1024 * 1024
  @max_depth 64

  @typedoc "Why a text cannot be read."
  @type reason :: :too_large | :too_deep | {:syntax, line :: pos_integer()}

  @doc """
  The terms of a text, in order.

      iex> SdmapBeam.TermText.read(~S|{application, demo, [{vsn, "0.1.0"}]}.|)
      {:ok, [{:tuple, [{:atom, "application"}, {:atom, "demo"}, [{:tuple, [{:atom, "vsn"}, ~c"0.1.0"]}]]}]}
  """
  @spec read(binary()) :: {:ok, [SdmapBeam.Term.t()]} | {:error, reason()}
  def read(text) when byte_size(text) > @max_size, do: {:error, :too_large}

  def read(text) do
    with true <- String.valid?(text) || {:error, {:syntax, 1}},
         {:ok, tokens} <- tokens(text, 1, []) do
      forms(tokens, [])
    end
  end

  ## Tokens: {kind, value, line}

  defp tokens(<<>>, _line, acc), do: {:ok, Enum.reverse(acc)}
  defp tokens(<<?\n, rest::binary>>, line, acc), do: tokens(rest, line + 1, acc)

  defp tokens(<<c, rest::binary>>, line, acc) when c in [?\s, ?\t, ?\r, ?\f],
    do: tokens(rest, line, acc)

  defp tokens(<<?%, rest::binary>>, line, acc) do
    case :binary.split(rest, "\n") do
      [_comment, rest] -> tokens(rest, line + 1, acc)
      [_comment] -> tokens(<<>>, line, acc)
    end
  end

  defp tokens(<<"<<", rest::binary>>, line, acc),
    do: tokens(rest, line, [{:"<<", nil, line} | acc])

  defp tokens(<<">>", rest::binary>>, line, acc),
    do: tokens(rest, line, [{:">>", nil, line} | acc])

  defp tokens(<<"=>", rest::binary>>, line, acc),
    do: tokens(rest, line, [{:"=>", nil, line} | acc])

  defp tokens(<<"\#{", rest::binary>>, line, acc),
    do: tokens(rest, line, [{:"\#{", nil, line} | acc])

  @punctuation %{?{ => :"{", ?} => :"}", ?[ => :"[", ?] => :"]", ?, => :",", ?| => :|}

  defp tokens(<<c, rest::binary>>, line, acc) when is_map_key(@punctuation, c),
    do: tokens(rest, line, [{@punctuation[c], nil, line} | acc])

  defp tokens(<<?., rest::binary>>, line, acc), do: tokens(rest, line, [{:dot, nil, line} | acc])

  defp tokens(<<?", rest::binary>>, line, acc) do
    with {:ok, chars, rest, lines} <- quoted(rest, ?", []),
         do: tokens(rest, line + lines, [{:string, chars, line} | acc])
  end

  defp tokens(<<?', rest::binary>>, line, acc) do
    with {:ok, chars, rest, lines} <- quoted(rest, ?', []),
         do: tokens(rest, line + lines, [{:atom, List.to_string(chars), line} | acc])
  end

  defp tokens(<<?$, rest::binary>>, line, acc) do
    case char(rest) do
      {:ok, c, rest} -> tokens(rest, line, [{:integer, c, line} | acc])
      :error -> {:error, {:syntax, line}}
    end
  end

  defp tokens(<<?-, c, _::binary>> = <<_, rest::binary>>, line, acc) when c in ?0..?9 do
    with {:ok, number, rest} <- number(rest, line), do: tokens(rest, line, [negate(number) | acc])
  end

  defp tokens(<<c, _::binary>> = text, line, acc) when c in ?0..?9 do
    with {:ok, number, rest} <- number(text, line), do: tokens(rest, line, [number | acc])
  end

  defp tokens(<<c, _::binary>> = text, line, acc) when c in ?a..?z do
    [name] = Regex.run(~r/^[a-z][A-Za-z0-9_@]*/, text)
    rest = binary_part(text, byte_size(name), byte_size(text) - byte_size(name))
    tokens(rest, line, [{:atom, name, line} | acc])
  end

  defp tokens(_text, line, _acc), do: {:error, {:syntax, line}}

  defp negate({kind, value, line}), do: {kind, -value, line}

  defp number(text, line) do
    case Regex.run(~r/^(?:(\d+)#([0-9A-Za-z_]+)|\d[\d_]*(\.\d[\d_]*([eE][-+]?\d+)?)?)/, text) do
      [match | groups] ->
        rest = binary_part(text, byte_size(match), byte_size(text) - byte_size(match))

        case number_value(match, groups) do
          {:ok, {kind, value}} -> {:ok, {kind, value, line}, rest}
          :error -> {:error, {:syntax, line}}
        end

      nil ->
        {:error, {:syntax, line}}
    end
  end

  defp number_value(_match, [base, digits | _]) when base != "" do
    with {base, ""} when base in 2..36 <- Integer.parse(base),
         {value, ""} <- Integer.parse(String.replace(digits, "_", ""), base),
         do: {:ok, {:integer, value}},
         else: (_ -> :error)
  end

  defp number_value(match, _groups) do
    clean = String.replace(match, "_", "")

    if String.contains?(clean, ".") do
      case Float.parse(clean) do
        {value, ""} -> {:ok, {:float, value}}
        _ -> :error
      end
    else
      {:ok, {:integer, String.to_integer(clean)}}
    end
  end

  # The characters of a quoted string or atom up to the closing quote,
  # with the number of line breaks in it.
  defp quoted(text, quote, acc, lines \\ 0)

  defp quoted(<<quote, rest::binary>>, quote, acc, lines),
    do: {:ok, Enum.reverse(acc), rest, lines}

  defp quoted(<<?\\, _::binary>> = text, quote, acc, lines) do
    case char(text) do
      {:ok, c, rest} -> quoted(rest, quote, [c | acc], lines)
      :error -> {:error, {:syntax, 1 + lines}}
    end
  end

  defp quoted(<<c::utf8, rest::binary>>, quote, acc, lines),
    do: quoted(rest, quote, [c | acc], if(c == ?\n, do: lines + 1, else: lines))

  defp quoted(<<>>, _quote, _acc, lines), do: {:error, {:syntax, 1 + lines}}

  @escapes %{
    ?b => ?\b,
    ?d => 127,
    ?e => 27,
    ?f => ?\f,
    ?n => ?\n,
    ?r => ?\r,
    ?s => ?\s,
    ?t => ?\t,
    ?v => ?\v
  }

  defp char(<<?\\, ?x, ?{, rest::binary>>) do
    with [hex, rest] <- :binary.split(rest, "}"),
         {value, ""} <- Integer.parse(hex, 16),
         true <- value <= 0x10FFFF do
      {:ok, value, rest}
    else
      _ -> :error
    end
  end

  defp char(<<?\\, ?x, hex::binary-2, rest::binary>>) do
    case Integer.parse(hex, 16) do
      {value, ""} -> {:ok, value, rest}
      _ -> :error
    end
  end

  defp char(<<?\\, ?^, c, rest::binary>>), do: {:ok, Bitwise.band(c, 31), rest}

  defp char(<<?\\, d, _::binary>> = <<_, rest::binary>>) when d in ?0..?7 do
    [octal] = Regex.run(~r/^[0-7]{1,3}/, rest)

    {:ok, String.to_integer(octal, 8),
     binary_part(rest, byte_size(octal), byte_size(rest) - byte_size(octal))}
  end

  defp char(<<?\\, c::utf8, rest::binary>>), do: {:ok, Map.get(@escapes, c, c), rest}
  defp char(<<c::utf8, rest::binary>>), do: {:ok, c, rest}
  defp char(_text), do: :error

  ## Terms

  defp forms([], acc), do: {:ok, Enum.reverse(acc)}

  defp forms(tokens, acc) do
    case term(tokens, 0) do
      {:ok, term, [{:dot, _, _} | rest]} -> forms(rest, [term | acc])
      {:ok, _term, rest} -> syntax(rest)
      {:error, _} = error -> error
    end
  end

  defp term(_tokens, depth) when depth > @max_depth, do: {:error, :too_deep}
  defp term([{:atom, name, _} | rest], _d), do: {:ok, {:atom, name}, rest}
  defp term([{:integer, value, _} | rest], _d), do: {:ok, value, rest}
  defp term([{:float, value, _} | rest], _d), do: {:ok, {:float, value}, rest}
  defp term([{:string, chars, _} | rest], _d), do: strings(rest, chars)

  defp term([{:"{", _, _}, {:"}", _, _} | rest], _d), do: {:ok, {:tuple, []}, rest}

  defp term([{:"{", _, _} | rest], d) do
    with {:ok, elements, rest} <- elements(rest, d + 1, :"}", []),
         do: {:ok, {:tuple, elements}, rest}
  end

  defp term([{:"[", _, _}, {:"]", _, _} | rest], _d), do: {:ok, [], rest}

  defp term([{:"[", _, _} | rest], d) do
    with {:ok, elements, rest} <- list_elements(rest, d + 1, []) do
      case rest do
        [{:"]", _, _} | rest] -> {:ok, elements, rest}
        [{:|, _, _} | rest] -> list_tail(elements, rest, d + 1)
        rest -> syntax(rest)
      end
    end
  end

  defp term([{:"\#{", _, _}, {:"}", _, _} | rest], _d), do: {:ok, {:map, []}, rest}

  defp term([{:"\#{", _, _} | rest], d) do
    with {:ok, pairs, rest} <- pairs(rest, d + 1, []), do: {:ok, {:map, pairs}, rest}
  end

  defp term([{:"<<", _, _}, {:">>", _, _} | rest], _d), do: {:ok, <<>>, rest}
  defp term([{:"<<", _, _} | rest], _d), do: bytes(rest, [])

  defp term(tokens, _d), do: syntax(tokens)

  defp list_tail(elements, tokens, d) do
    case term(tokens, d) do
      {:ok, tail, [{:"]", _, _} | rest]} -> {:ok, cons(elements, tail), rest}
      {:ok, _tail, rest} -> syntax(rest)
      error -> error
    end
  end

  # Adjacent strings are one string, as in Erlang.
  defp strings([{:string, more, _} | rest], chars), do: strings(rest, chars ++ more)
  defp strings(rest, chars), do: {:ok, chars, rest}

  defp elements(tokens, d, close, acc) do
    with {:ok, term, rest} <- term(tokens, d) do
      case rest do
        [{:",", _, _} | rest] -> elements(rest, d, close, [term | acc])
        [{^close, _, _} | rest] -> {:ok, Enum.reverse([term | acc]), rest}
        rest -> syntax(rest)
      end
    end
  end

  defp list_elements(tokens, d, acc) do
    with {:ok, term, rest} <- term(tokens, d) do
      case rest do
        [{:",", _, _} | rest] -> list_elements(rest, d, [term | acc])
        rest -> {:ok, Enum.reverse([term | acc]), rest}
      end
    end
  end

  defp cons(elements, tail) when is_list(tail), do: elements ++ tail
  defp cons(elements, {:improper_list, more, tail}), do: {:improper_list, elements ++ more, tail}
  defp cons(elements, tail), do: {:improper_list, elements, tail}

  defp pairs(tokens, d, acc) do
    with {:ok, key, [{:"=>", _, _} | rest]} <- term(tokens, d),
         {:ok, value, rest} <- term(rest, d) do
      case rest do
        [{:",", _, _} | rest] -> pairs(rest, d, [{key, value} | acc])
        [{:"}", _, _} | rest] -> {:ok, Enum.reverse([{key, value} | acc]), rest}
        rest -> syntax(rest)
      end
    else
      {:ok, _key, rest} -> syntax(rest)
      error -> error
    end
  end

  defp bytes([{:string, chars, _} | rest], acc) do
    if Enum.all?(chars, &(&1 <= 255)), do: bytes_next(rest, [acc, chars]), else: syntax(rest)
  end

  defp bytes([{:integer, value, _} | rest], acc) when value in 0..255,
    do: bytes_next(rest, [acc, value])

  defp bytes(tokens, _acc), do: syntax(tokens)

  defp bytes_next([{:",", _, _} | rest], acc), do: bytes(rest, acc)
  defp bytes_next([{:">>", _, _} | rest], acc), do: {:ok, IO.iodata_to_binary(acc), rest}
  defp bytes_next(tokens, _acc), do: syntax(tokens)

  defp syntax([{_, _, line} | _]), do: {:error, {:syntax, line}}
  defp syntax([]), do: {:error, {:syntax, 1}}
end
