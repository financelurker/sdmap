# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Atoms do
  @moduledoc """
  The atom table of a BEAM file, from its `AtU8` chunk (UTF-8 names) or,
  in files of old compilers, its `Atom` chunk (Latin-1 names).

  The names stay strings: no atom is created. A negative count means that
  the length of each name is in the compact term encoding (OTP 28 and
  later); otherwise it is one byte.
  """

  alias SdmapBeam.Compact

  @typedoc "The names of the atoms; the first one (index 1) is the module's name."
  @type t :: [String.t()]

  @doc "Reads the atom table from the chunks of a BEAM file."
  @spec read(%{String.t() => binary()}) ::
          {:ok, t()} | {:error, :malformed | {:missing_chunk, String.t()}}
  def read(%{"AtU8" => data}), do: table(data, :utf8)
  def read(%{"Atom" => data}), do: table(data, :latin1)
  def read(_chunks), do: {:error, {:missing_chunk, "AtU8"}}

  defp table(<<count::32-signed, rest::binary>>, encoding) do
    compact? = count < 0
    count = abs(count)

    if count > byte_size(rest),
      do: {:error, :malformed},
      else: names(rest, count, compact?, encoding, [])
  end

  defp table(_data, _encoding), do: {:error, :malformed}

  defp names(_rest, 0, _compact?, _encoding, acc), do: {:ok, Enum.reverse(acc)}

  defp names(rest, count, compact?, encoding, acc) do
    with {:ok, length, rest} <- length(rest, compact?),
         <<name::binary-size(^length), rest::binary>> <- rest,
         {:ok, name} <- text(name, encoding) do
      names(rest, count - 1, compact?, encoding, [name | acc])
    else
      _ -> {:error, :malformed}
    end
  end

  defp length(rest, true), do: Compact.read_unsigned(rest)
  defp length(<<length, rest::binary>>, false), do: {:ok, length, rest}
  defp length(_rest, false), do: {:error, :malformed}

  defp text(name, :utf8), do: if(String.valid?(name), do: {:ok, name}, else: :error)
  defp text(name, :latin1), do: {:ok, :unicode.characters_to_binary(name, :latin1)}
end
