# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Records do
  @moduledoc """
  The native records that an Erlang module defines (Erlang/OTP 29 and
  later), from its `Recs` chunk. A record defined with `-record(name, …)`
  is a tuple and leaves no definition in the BEAM file.

  The chunk has a version, the number of records and the number of their
  fields, then each record as an instruction: an opcode byte, its name and
  whether the module exports it as atoms, and the list of its fields, each
  an atom and its default value or `0` for none.
  """

  alias SdmapBeam.Compact

  @version 0

  @typedoc "A record: its name, its fields in order, and whether other modules may use them."
  @type native :: %{name: String.t(), fields: [String.t()], exported?: boolean()}

  @doc """
  The native records of a module in the order of the chunk, given its atom
  table (`SdmapBeam.Atoms.read/1`); none without the chunk.
  """
  @spec read(%{String.t() => binary()}, SdmapBeam.Atoms.t()) ::
          {:ok, [native()]} | {:error, :malformed}
  def read(%{"Recs" => <<@version::32, count::32, _fields::32, rest::binary>>}, atoms)
      when count <= byte_size(rest),
      do: records(count, rest, List.to_tuple(atoms), [])

  def read(%{"Recs" => _}, _atoms), do: {:error, :malformed}
  def read(_chunks, _atoms), do: {:ok, []}

  defp records(0, _rest, _atoms, acc), do: {:ok, Enum.reverse(acc)}

  defp records(n, <<_opcode, rest::binary>>, atoms, acc) do
    with {:ok, name, rest} <- atom(rest, atoms),
         {:ok, exported, rest} <- atom(rest, atoms),
         {:ok, {:list, list}, rest} <- Compact.operand(rest),
         {:ok, fields} <- fields(list, atoms, []) do
      record = %{name: name, fields: fields, exported?: exported == "true"}
      records(n - 1, rest, atoms, [record | acc])
    else
      _ -> {:error, :malformed}
    end
  end

  defp records(_n, _rest, _atoms, _acc), do: {:error, :malformed}

  defp atom(rest, atoms) do
    with {:ok, {2, i}, rest} when i in 1..tuple_size(atoms)//1 <- Compact.operand(rest),
         do: {:ok, elem(atoms, i - 1), rest}
  end

  defp fields([{2, i}, _default | rest], atoms, acc) when i in 1..tuple_size(atoms)//1,
    do: fields(rest, atoms, [elem(atoms, i - 1) | acc])

  defp fields([], _atoms, acc), do: {:ok, Enum.reverse(acc)}
  defp fields(_list, _atoms, _acc), do: :error
end
