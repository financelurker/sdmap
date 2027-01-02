# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Term do
  @moduledoc """
  Decodes Erlang's external term format (as `term_to_binary/1` writes it,
  and as the `Attr` chunk of a BEAM file holds the module's attributes)
  without creating atoms.

  Terms are represented as plain data:

    * an atom as `{:atom, name}`
    * an integer as an integer, a float as `{:float, value}`
    * a tuple as `{:tuple, elements}`
    * a proper list as a list, an improper one as
      `{:improper_list, elements, tail}`
    * a binary as a binary, a bit string as a bit string
    * a map as `{:map, pairs}`, the pairs in the order of the encoding
    * an external function (`&Mod.fun/arity`) as
      `{:export, module, function, arity}`, module and function by name

  Compressed terms, pids, ports, references and other funs are not
  supported.
  Nesting deeper than #{64} levels and integers of more than #{64} bytes
  are refused.
  """

  @max_depth 64
  @max_big_bytes 64

  @typedoc "A decoded term."
  @type t ::
          {:atom, String.t()}
          | integer()
          | {:float, float()}
          | {:tuple, [t()]}
          | [t()]
          | {:improper_list, [t()], t()}
          | bitstring()
          | {:map, [{t(), t()}]}
          | {:export, String.t(), String.t(), non_neg_integer()}

  @typedoc "Why a binary cannot be decoded."
  @type reason :: :malformed | :unsupported | :too_deep

  @doc "Decodes a whole binary that starts with the version byte 131."
  @spec decode(binary()) :: {:ok, t()} | {:error, reason()}
  def decode(<<131, rest::binary>>) do
    case term(rest, 0) do
      {:ok, term, <<>>} -> {:ok, term}
      {:ok, _term, _rest} -> {:error, :malformed}
      {:error, _} = error -> error
    end
  end

  def decode(_binary), do: {:error, :malformed}

  @doc """
  The text of a string term: a binary that is valid UTF-8, or a list of
  code points, as Erlang writes strings. Anything else gives `:error`.
  """
  @spec text(t()) :: {:ok, String.t()} | :error
  def text(binary) when is_binary(binary),
    do: if(String.valid?(binary), do: {:ok, binary}, else: :error)

  def text(list) when is_list(list) do
    if Enum.all?(list, &(is_integer(&1) and &1 >= 0 and &1 <= 0x10FFFF)) do
      case :unicode.characters_to_binary(list) do
        binary when is_binary(binary) -> {:ok, binary}
        _ -> :error
      end
    else
      :error
    end
  end

  def text(_term), do: :error

  @doc """
  The names of the atoms in a term, in the order they appear, with
  repeats: those of an external function are its module and function.

      iex> SdmapBeam.Term.atoms({:tuple, [{:atom, "ok"}, [{:export, "Elixir.Enum", "map", 2}]]})
      ["ok", "Elixir.Enum", "map"]
  """
  @spec atoms(t()) :: [String.t()]
  def atoms(term), do: term |> atoms([]) |> Enum.reverse()

  defp atoms({:atom, name}, acc), do: [name | acc]
  defp atoms({:export, module, function, _arity}, acc), do: [function, module | acc]
  defp atoms({:tuple, elements}, acc), do: Enum.reduce(elements, acc, &atoms/2)
  defp atoms({:improper_list, elements, tail}, acc), do: atoms(tail, atoms(elements, acc))

  defp atoms({:map, pairs}, acc),
    do: Enum.reduce(pairs, acc, &atoms(elem(&1, 1), atoms(elem(&1, 0), &2)))

  defp atoms(list, acc) when is_list(list), do: Enum.reduce(list, acc, &atoms/2)
  defp atoms(_term, acc), do: acc

  @doc """
  The texts in a term, at any depth, in the order they appear, with
  repeats: binaries and lists of code points, as `text/1` reads them.

      iex> SdmapBeam.Term.texts({:tuple, ["a", [~c"b", 1], {:atom, "c"}]})
      ["a", "b"]
  """
  @spec texts(t()) :: [String.t()]
  def texts(term), do: term |> texts([]) |> Enum.reverse()

  defp texts({:tuple, elements}, acc), do: Enum.reduce(elements, acc, &texts/2)
  defp texts({:improper_list, elements, tail}, acc), do: texts(tail, texts(elements, acc))

  defp texts({:map, pairs}, acc),
    do: Enum.reduce(pairs, acc, &texts(elem(&1, 1), texts(elem(&1, 0), &2)))

  defp texts([_ | _] = list, acc) do
    case text(list) do
      {:ok, text} -> [text | acc]
      :error -> Enum.reduce(list, acc, &texts/2)
    end
  end

  defp texts(binary, acc) when is_binary(binary),
    do: if(String.valid?(binary), do: [binary | acc], else: acc)

  defp texts(_term, acc), do: acc

  defp term(_rest, depth) when depth > @max_depth, do: {:error, :too_deep}

  # Integers
  defp term(<<97, int, rest::binary>>, _d), do: {:ok, int, rest}
  defp term(<<98, int::32-signed, rest::binary>>, _d), do: {:ok, int, rest}

  defp term(<<110, n, sign, rest::binary>>, _d), do: big(n, sign, rest)
  defp term(<<111, n::32, sign, rest::binary>>, _d), do: big(n, sign, rest)

  # Floats
  defp term(<<70, bits::binary-8, rest::binary>>, _d) do
    case bits do
      <<float::float-64>> -> {:ok, {:float, float}, rest}
      _ -> {:error, :malformed}
    end
  end

  # Atoms (ATOM_EXT and SMALL_ATOM_EXT are Latin-1)
  defp term(<<100, n::16, name::binary-size(n), rest::binary>>, _d), do: latin1(name, rest)
  defp term(<<115, n, name::binary-size(n), rest::binary>>, _d), do: latin1(name, rest)
  defp term(<<118, n::16, name::binary-size(n), rest::binary>>, _d), do: utf8(name, rest)
  defp term(<<119, n, name::binary-size(n), rest::binary>>, _d), do: utf8(name, rest)

  # Tuples
  defp term(<<104, arity, rest::binary>>, d), do: tuple(arity, rest, d)
  defp term(<<105, arity::32, rest::binary>>, d), do: tuple(arity, rest, d)

  # Lists
  defp term(<<106, rest::binary>>, _d), do: {:ok, [], rest}

  defp term(<<107, n::16, chars::binary-size(n), rest::binary>>, _d),
    do: {:ok, :binary.bin_to_list(chars), rest}

  defp term(<<108, n::32, rest::binary>>, d) when n <= byte_size(rest) do
    with {:ok, elements, rest} <- terms(n, rest, d + 1, []),
         {:ok, tail, rest} <- term(rest, d + 1) do
      case tail do
        [] -> {:ok, elements, rest}
        tail -> {:ok, {:improper_list, elements, tail}, rest}
      end
    end
  end

  # Binaries
  defp term(<<109, n::32, bytes::binary-size(n), rest::binary>>, _d), do: {:ok, bytes, rest}

  defp term(<<77, n::32, bits, bytes::binary-size(n), rest::binary>>, _d)
       when n > 0 and bits in 1..8 do
    keep = (n - 1) * 8 + bits
    <<value::bitstring-size(^keep), _::bitstring>> = bytes
    {:ok, value, rest}
  end

  # Maps
  defp term(<<116, arity::32, rest::binary>>, d) when arity * 2 <= byte_size(rest) do
    with {:ok, flat, rest} <- terms(arity * 2, rest, d + 1, []) do
      {:ok, {:map, pairs(flat)}, rest}
    end
  end

  # External functions: module, function and arity
  defp term(<<113, rest::binary>>, d) do
    with {:ok, {:atom, module}, rest} <- term(rest, d + 1),
         {:ok, {:atom, function}, rest} <- term(rest, d + 1),
         {:ok, arity, rest} when is_integer(arity) and arity in 0..255 <- term(rest, d + 1) do
      {:ok, {:export, module, function, arity}, rest}
    else
      {:error, _} = error -> error
      _ -> {:error, :malformed}
    end
  end

  # Compressed terms, pids, ports, references, other funs, floats as text
  defp term(<<tag, _::binary>>, _d)
       when tag in [80, 88, 89, 90, 99, 101, 102, 103, 112, 114, 117],
       do: {:error, :unsupported}

  defp term(_rest, _d), do: {:error, :malformed}

  defp big(n, _sign, _rest) when n > @max_big_bytes, do: {:error, :unsupported}

  defp big(n, sign, rest) when sign in [0, 1] do
    case rest do
      <<digits::binary-size(^n), rest::binary>> ->
        value = :binary.decode_unsigned(digits, :little)
        {:ok, if(sign == 1, do: -value, else: value), rest}

      _ ->
        {:error, :malformed}
    end
  end

  defp big(_n, _sign, _rest), do: {:error, :malformed}

  defp latin1(name, rest), do: {:ok, {:atom, :unicode.characters_to_binary(name, :latin1)}, rest}

  defp utf8(name, rest),
    do: if(String.valid?(name), do: {:ok, {:atom, name}, rest}, else: {:error, :malformed})

  defp tuple(arity, rest, _d) when arity > byte_size(rest), do: {:error, :malformed}

  defp tuple(arity, rest, d) do
    with {:ok, elements, rest} <- terms(arity, rest, d + 1, []),
         do: {:ok, {:tuple, elements}, rest}
  end

  defp terms(0, rest, _d, acc), do: {:ok, Enum.reverse(acc), rest}

  defp terms(n, rest, d, acc) do
    with {:ok, term, rest} <- term(rest, d), do: terms(n - 1, rest, d, [term | acc])
  end

  defp pairs([key, value | rest]), do: [{key, value} | pairs(rest)]
  defp pairs([]), do: []
end
