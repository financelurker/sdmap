# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaIo.Apis do
  @moduledoc """
  The JDK methods that read or write files, and where their path is.

  Each use says which value names the path (an argument by index, or the
  object the method is called on), whether the code reads or writes it,
  and whether it is a file (`:path`: a file, or the folder of files whose
  names vary) or a folder whose files the code lists (`:folder`, with the
  index of a glob argument, if any). A value is only taken if its declared
  type can name a file: `String`, `File` or `Path` (for `Scanner`, only
  `File` and `Path`, since `Scanner(String)` scans the text itself).

    * `java.io`: `FileInputStream`, `FileReader`, `Scanner` (read),
      `FileOutputStream`, `FileWriter`, `PrintWriter`, `PrintStream`
      (write), `RandomAccessFile` (read, and write unless its mode is
      `"r"`); `File.delete`, `createNewFile`, `renameTo` (write) and
      `listFiles`, `list` (the folder, read).
    * `java.nio.file.Files`: `readAllBytes`, `readAllLines`, `readString`,
      `lines`, `newBufferedReader`, `newInputStream` (read); `write`,
      `writeString`, `newBufferedWriter`, `newOutputStream`, `createFile`,
      `delete`, `deleteIfExists` (write); `copy` (reads its source, writes
      its target), `move` (writes both); `list`, `walk` and
      `newDirectoryStream` with its glob (the folder, read).
  """

  @typedoc "Where the path is: an argument by index, or the receiver."
  @type where :: {:arg, non_neg_integer()} | :receiver

  @typedoc """
  What the code does with the path: `:path` for a file or the folder of
  varying files, `{:folder, glob}` for a folder it lists (`glob` the index
  of a glob argument, or `nil`).
  """
  @type form :: :path | {:folder, non_neg_integer() | nil}

  @typedoc "One use of a path by a call."
  @type use :: %{where: where(), access: :read | :write, form: form()}

  @paths ~w(java.lang.String java.io.File java.nio.file.Path)
  @files_only ~w(java.io.File java.nio.file.Path)

  @read_streams ~w(java.io.FileInputStream java.io.FileReader)
  @write_streams ~w(java.io.FileOutputStream java.io.FileWriter java.io.PrintWriter
                    java.io.PrintStream)

  @files "java.nio.file.Files"
  @files_read ~w(readAllBytes readAllLines readString lines newBufferedReader newInputStream)
  @files_write ~w(write writeString newBufferedWriter newOutputStream createFile delete
                  deleteIfExists)

  @doc "The methods to look for, as class and method name."
  @spec targets() :: [{String.t(), String.t()}]
  def targets do
    Enum.sort(
      for(c <- @read_streams ++ @write_streams, do: {c, "<init>"}) ++
        [
          {"java.util.Scanner", "<init>"},
          {"java.io.RandomAccessFile", "<init>"},
          {"java.io.File", "delete"},
          {"java.io.File", "createNewFile"},
          {"java.io.File", "renameTo"},
          {"java.io.File", "listFiles"},
          {"java.io.File", "list"}
        ] ++
        for(
          name <-
            @files_read ++ @files_write ++ ~w(copy move list walk newDirectoryStream),
          do: {@files, name}
        )
    )
  end

  @doc """
  The uses of paths by a call of `class`, `name`, with the declared types
  of its parameters; `mode` gives the constant text of an argument, if the
  code holds one (for the mode of `RandomAccessFile`).
  """
  @spec uses(String.t(), String.t(), [String.t()], (non_neg_integer() -> String.t() | nil)) ::
          [use()]
  def uses(class, name, types, mode) do
    class
    |> raw(name, types, mode)
    |> Enum.filter(fn
      %{where: {:arg, i}, types: allowed} -> Enum.at(types, i) in allowed
      %{where: :receiver} -> true
    end)
    |> Enum.map(&Map.delete(&1, :types))
  end

  defp raw(class, "<init>", _types, _mode) when class in @read_streams,
    do: [use({:arg, 0}, :read, :path)]

  defp raw(class, "<init>", _types, _mode) when class in @write_streams,
    do: [use({:arg, 0}, :write, :path)]

  defp raw("java.util.Scanner", "<init>", _types, _mode),
    do: [%{use({:arg, 0}, :read, :path) | types: @files_only}]

  defp raw("java.io.RandomAccessFile", "<init>", _types, mode) do
    if mode.(1) == "r",
      do: [use({:arg, 0}, :read, :path)],
      else: [use({:arg, 0}, :read, :path), use({:arg, 0}, :write, :path)]
  end

  defp raw("java.io.File", name, _types, _mode) when name in ~w(delete createNewFile),
    do: [use(:receiver, :write, :path)]

  defp raw("java.io.File", "renameTo", _types, _mode),
    do: [use(:receiver, :write, :path), use({:arg, 0}, :write, :path)]

  defp raw("java.io.File", name, _types, _mode) when name in ~w(listFiles list),
    do: [use(:receiver, :read, {:folder, nil})]

  defp raw(@files, name, _types, _mode) when name in @files_read,
    do: [use({:arg, 0}, :read, :path)]

  defp raw(@files, name, _types, _mode) when name in @files_write,
    do: [use({:arg, 0}, :write, :path)]

  defp raw(@files, "copy", _types, _mode),
    do: [use({:arg, 0}, :read, :path), use({:arg, 1}, :write, :path)]

  defp raw(@files, "move", _types, _mode),
    do: [use({:arg, 0}, :write, :path), use({:arg, 1}, :write, :path)]

  defp raw(@files, name, _types, _mode) when name in ~w(list walk),
    do: [use({:arg, 0}, :read, {:folder, nil})]

  defp raw(@files, "newDirectoryStream", types, _mode) do
    glob = if Enum.at(types, 1) == "java.lang.String", do: 1
    [use({:arg, 0}, :read, {:folder, glob})]
  end

  defp raw(_class, _name, _types, _mode), do: []

  defp use(where, access, form), do: %{where: where, access: access, form: form, types: @paths}
end
