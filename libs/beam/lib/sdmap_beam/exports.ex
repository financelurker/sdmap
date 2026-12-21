# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Exports do
  @moduledoc """
  The exported functions of a BEAM file, from its `ExpT` chunk: for each,
  the index of its name in the atom table, its arity and its label.
  """

  @typedoc "An exported function: its name and arity, as in the file."
  @type export :: {name :: String.t(), arity :: non_neg_integer()}

  @doc """
  The exports, sorted by name, then arity, each once. Needs the atom table
  (`SdmapBeam.Atoms.read/1`) to name them.
  """
  @spec read(%{String.t() => binary()}, SdmapBeam.Atoms.t()) ::
          {:ok, [export()]} | {:error, :malformed | {:missing_chunk, String.t()}}
  def read(%{"ExpT" => <<count::32, rest::binary>>}, atoms) when count * 12 == byte_size(rest) do
    atoms = List.to_tuple(atoms)

    exports =
      for <<index::32, arity::32, _label::32 <- rest>> do
        if index >= 1 and index <= tuple_size(atoms) and arity <= 255,
          do: {elem(atoms, index - 1), arity},
          else: :malformed
      end

    if :malformed in exports,
      do: {:error, :malformed},
      else: {:ok, exports |> Enum.uniq() |> Enum.sort()}
  end

  def read(%{"ExpT" => _data}, _atoms), do: {:error, :malformed}
  def read(_chunks, _atoms), do: {:error, {:missing_chunk, "ExpT"}}
end
