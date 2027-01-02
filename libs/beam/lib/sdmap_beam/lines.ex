# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Lines do
  @moduledoc """
  The names of the source files and the line numbers that the `Line`
  chunk of a BEAM file records.

  The chunk has a header (version, flags, the number of instructions, of
  line items and of file names), the line items in the compact term
  encoding (a line as tag i; a switch to another file as tag a, followed
  by its line), and the file names, each with a 16-bit length.

  Code that a macro or an include file brings into a module keeps the
  lines of the file it was written in: `use GenServer` adds functions
  whose calls have lines of `gen_server.ex`. These are not lines of the
  module. Its own source is the file of its first line item, since both
  compilers put the functions written in the module first. An Erlang
  module whose source has no name there has the file 0. Elixir writes the
  module's own source as a relative path, so if the first file of an
  Elixir module is absolute, all its lines come from macros.
  """

  alias SdmapBeam.Compact

  @elixir [".ex", ".exs"]
  # The files of Erlang code, whose functions have lines of their own file.
  @erlang [".erl", ".hrl", ".yrl", ".xrl"]

  @doc """
  The names of the files, in the order of the chunk. A file without a
  `Line` chunk has none.
  """
  @spec files(%{String.t() => binary()}) :: {:ok, [String.t()]} | {:error, :malformed}
  def files(chunks) do
    with {:ok, _items, names} <- read(chunks), do: {:ok, names}
  end

  @doc """
  The name of the module's own source file as the compiler recorded it, or
  `nil` if it recorded none.
  """
  @spec source(%{String.t() => binary()}) :: {:ok, String.t() | nil} | {:error, :malformed}
  def source(chunks) do
    with {:ok, items, names} <- read(chunks) do
      case own(items, names) do
        file when file in [0, nil] -> {:ok, nil}
        file -> {:ok, names |> Enum.at(file - 1) |> named()}
      end
    end
  end

  @doc """
  The line items, in the order of the chunk: item `n` of a `line`
  instruction is the `n`-th of them. Each has the line in the module's own
  source that it stands for where it is the line of a step in the code,
  and where it is the line of a whole function, `0` for none. They differ
  for a function that an Elixir macro adds: its steps have lines of the
  macro's file, but the function has the line on which the module uses the
  macro, although the chunk names the macro's file there too. A file
  without a `Line` chunk has no items.
  """
  @spec items(%{String.t() => binary()}) ::
          {:ok, [{step :: non_neg_integer(), function :: non_neg_integer()}]}
          | {:error, :malformed}
  def items(chunks) do
    with {:ok, items, names} <- read(chunks) do
      own = own(items, names)
      macro? = names |> Enum.map(&(Path.extname(&1) not in @erlang)) |> List.to_tuple()

      {:ok,
       for {file, line} <- items do
         cond do
           file == own -> {line, line}
           file > 0 and file <= tuple_size(macro?) and elem(macro?, file - 1) -> {0, line}
           true -> {0, 0}
         end
       end}
    end
  end

  defp named(""), do: nil
  defp named(name), do: name

  defp own([], _names), do: nil
  defp own([{0, _line} | _], _names), do: 0

  defp own([{file, _line} | _], names) do
    name = Enum.at(names, file - 1, "")
    if Path.type(name) == :absolute and Path.extname(name) in @elixir, do: nil, else: file
  end

  defp read(%{"Line" => data}) do
    case data do
      <<0::32, _flags::32, _instructions::32, items::32, names::32, rest::binary>>
      when items <= byte_size(rest) and names * 2 <= byte_size(rest) ->
        with {:ok, items, rest} <- items(items, rest, 0, []),
             {:ok, names} <- names(names, rest, []),
             do: {:ok, items, names}

      _ ->
        {:error, :malformed}
    end
  end

  defp read(_chunks), do: {:ok, [], []}

  # The items as their file, by its number from 1 or 0 for the one without
  # a name, and line.
  defp items(0, rest, _file, acc), do: {:ok, Enum.reverse(acc), rest}

  defp items(n, rest, file, acc) do
    case Compact.read(rest) do
      {:ok, 1, line, rest} -> items(n - 1, rest, file, [{file, line} | acc])
      {:ok, 2, file, rest} -> items(n, rest, file, acc)
      _ -> {:error, :malformed}
    end
  end

  defp names(0, <<>>, acc), do: {:ok, Enum.reverse(acc)}

  defp names(n, <<length::16, name::binary-size(length), rest::binary>>, acc) when n > 0 do
    if String.valid?(name), do: names(n - 1, rest, [name | acc]), else: {:error, :malformed}
  end

  defp names(_n, _rest, _acc), do: {:error, :malformed}
end
