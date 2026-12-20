# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.Apis do
  @moduledoc """
  The methods that read or write files or classpath resources: of the
  JDK, Apache Commons IO and Guava, and where their path is.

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
      `newDirectoryStream` with its glob, `find` (the folder, read);
      `newByteChannel` (read, and write with a writing `StandardOpenOption`
      such as `WRITE`, `APPEND` or `CREATE`, else read).
    * `java.nio.channels`: `FileChannel.open` and
      `AsynchronousFileChannel.open`, by their options like
      `newByteChannel`.
    * `java.util.zip.ZipFile` and `java.util.jar.JarFile` (read).
    * Apache Commons IO, `org.apache.commons.io.FileUtils`:
      `readFileToString`, `readFileToByteArray`, `readLines`,
      `lineIterator`, `openInputStream` (read); `writeStringToFile`,
      `writeByteArrayToFile`, `writeLines`, `write`, `openOutputStream`,
      `touch`, `forceDelete`, `deleteQuietly` (write); `copyFile`,
      `copyDirectory` (read the source, write the target), `moveFile`
      (write both), `copyFileToDirectory`, `moveFileToDirectory` (the
      target folder, written); `listFiles`, `iterateFiles` (the folder,
      read).
    * Guava, `com.google.common.io.Files`: `readLines`, `asCharSource`,
      `asByteSource`, `toByteArray`, `newReader` (read); `write` (its
      second argument), `asCharSink`, `asByteSink`, `newWriter`, `touch`
      (write); `copy` (reads its source, writes a `File` target), `move`
      (write both).

  Files arriving (`:trigger`, the folder):

    * `Path.register` of a `WatchService`, with
      `StandardWatchEventKinds.ENTRY_CREATE` or `ENTRY_MODIFY`.

  Resources in the classpath (`{:classpath, :class}` for a name relative
  to the package of a class unless it starts with `/`,
  `{:classpath, :loader}` for a name from the root):

    * `Class.getResource`, `getResourceAsStream` and
      `ClassLoader.getResource`, `getResourceAsStream`, `getResources`,
      `getSystemResource`, `getSystemResourceAsStream`,
      `getSystemResources` (read).
  """

  @typedoc "Where the path is: an argument by index, or the receiver."
  @type where :: {:arg, non_neg_integer()} | :receiver

  @typedoc """
  What the code does with the path: `:path` for a file or the folder of
  varying files, `{:folder, glob}` for a folder it lists (`glob` the index
  of a glob argument, or `nil`), and `{:classpath, :class | :loader}`
  for a resource in the classpath. A path or folder with the prefix
  `classpath:` is a resource too, and one with `file:` a file.
  """
  @type form :: :path | {:folder, non_neg_integer() | nil} | {:classpath, :class | :loader}

  @typedoc "One use of a path by a call."
  @type use :: %{where: where(), access: :read | :write | :trigger, form: form()}

  @paths ~w(java.lang.String java.io.File java.nio.file.Path)
  @files_only ~w(java.io.File java.nio.file.Path)
  @names ~w(java.lang.String)

  @read_streams ~w(java.io.FileInputStream java.io.FileReader java.util.zip.ZipFile
                   java.util.jar.JarFile)
  @write_streams ~w(java.io.FileOutputStream java.io.FileWriter java.io.PrintWriter
                    java.io.PrintStream)

  @files "java.nio.file.Files"
  @files_read ~w(readAllBytes readAllLines readString lines newBufferedReader newInputStream)
  @file_utils "org.apache.commons.io.FileUtils"
  @utils_read ~w(readFileToString readFileToByteArray readLines lineIterator openInputStream)
  @utils_write ~w(writeStringToFile writeByteArrayToFile writeLines write openOutputStream touch
                  forceDelete deleteQuietly)
  @utils_other ~w(copyFile copyDirectory moveFile copyFileToDirectory moveFileToDirectory
                  listFiles iterateFiles)

  @guava "com.google.common.io.Files"
  @guava_read ~w(readLines asCharSource asByteSource toByteArray newReader)
  @guava_write ~w(asCharSink asByteSink newWriter touch)

  @channels ~w(java.nio.channels.FileChannel java.nio.channels.AsynchronousFileChannel)
  @writing_options ~w(WRITE APPEND CREATE CREATE_NEW TRUNCATE_EXISTING DELETE_ON_CLOSE)
  @files_write ~w(write writeString newBufferedWriter newOutputStream createFile delete
                  deleteIfExists)

  @class_resources ~w(getResource getResourceAsStream)
  @loader_resources ~w(getResource getResourceAsStream getResources getSystemResource
                       getSystemResourceAsStream getSystemResources)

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
        for(c <- @channels, do: {c, "open"}) ++
        for(
          name <-
            @files_read ++
              @files_write ++ ~w(copy move list walk find newDirectoryStream newByteChannel),
          do: {@files, name}
        ) ++
        for(name <- @utils_read ++ @utils_write ++ @utils_other, do: {@file_utils, name}) ++
        for(name <- @guava_read ++ @guava_write ++ ~w(write copy move), do: {@guava, name}) ++
        [{"java.nio.file.Path", "register"}] ++
        for(name <- @class_resources, do: {"java.lang.Class", name}) ++
        for(name <- @loader_resources, do: {"java.lang.ClassLoader", name})
    )
  end

  @typedoc """
  What else the bytecode says about a call: `constant` gives the constant
  text of an argument, if the code holds one (for the mode of
  `RandomAccessFile`); `fields` names the static fields the code loads
  for the call (for the `StandardOpenOption`s of a channel).
  """
  @type call_info :: %{
          constant: (non_neg_integer() -> String.t() | nil),
          fields: [{String.t(), String.t(), String.t()}]
        }

  @doc """
  The uses of paths by a call of `class`, `name`, with the declared types
  of its parameters and what else is known of the call.
  """
  @spec uses(String.t(), String.t(), [String.t()], call_info()) :: [use()]
  def uses(class, name, types, info) do
    class
    |> raw(name, types, info)
    |> Enum.filter(fn
      %{where: {:arg, i}, types: allowed} -> Enum.at(types, i) in allowed
      %{where: :receiver} -> true
    end)
    |> Enum.map(&Map.delete(&1, :types))
  end

  # A folder watched for files that are created or changed.
  defp raw("java.nio.file.Path", "register", _types, info) do
    kinds = for {"java.nio.file.StandardWatchEventKinds", kind, _} <- info.fields, do: kind

    if Enum.any?(kinds, &(&1 in ~w(ENTRY_CREATE ENTRY_MODIFY))),
      do: [use(:receiver, :trigger, {:folder, nil})],
      else: []
  end

  defp raw("java.lang.Class", name, _types, _info) when name in @class_resources,
    do: [%{use({:arg, 0}, :read, {:classpath, :class}) | types: @names}]

  defp raw("java.lang.ClassLoader", name, _types, _info) when name in @loader_resources,
    do: [%{use({:arg, 0}, :read, {:classpath, :loader}) | types: @names}]

  defp raw(class, "<init>", _types, _info) when class in @read_streams,
    do: [use({:arg, 0}, :read, :path)]

  defp raw(class, "<init>", _types, _info) when class in @write_streams,
    do: [use({:arg, 0}, :write, :path)]

  defp raw("java.util.Scanner", "<init>", _types, _info),
    do: [%{use({:arg, 0}, :read, :path) | types: @files_only}]

  defp raw("java.io.RandomAccessFile", "<init>", _types, info) do
    if info.constant.(1) == "r",
      do: [use({:arg, 0}, :read, :path)],
      else: [use({:arg, 0}, :read, :path), use({:arg, 0}, :write, :path)]
  end

  defp raw("java.io.File", name, _types, _info) when name in ~w(delete createNewFile),
    do: [use(:receiver, :write, :path)]

  defp raw("java.io.File", "renameTo", _types, _info),
    do: [use(:receiver, :write, :path), use({:arg, 0}, :write, :path)]

  defp raw("java.io.File", name, _types, _info) when name in ~w(listFiles list),
    do: [use(:receiver, :read, {:folder, nil})]

  defp raw(@files, name, _types, _info) when name in @files_read,
    do: [use({:arg, 0}, :read, :path)]

  defp raw(@files, name, _types, _info) when name in @files_write,
    do: [use({:arg, 0}, :write, :path)]

  defp raw(@files, "copy", _types, _info),
    do: [use({:arg, 0}, :read, :path), use({:arg, 1}, :write, :path)]

  defp raw(@files, "move", _types, _info),
    do: [use({:arg, 0}, :write, :path), use({:arg, 1}, :write, :path)]

  defp raw(class, "open", _types, info) when class in @channels, do: by_options(info)
  defp raw(@files, "newByteChannel", _types, info), do: by_options(info)

  defp raw(@files, name, _types, _info) when name in ~w(list walk find),
    do: [use({:arg, 0}, :read, {:folder, nil})]

  defp raw(@files, "newDirectoryStream", types, _mode) do
    glob = if Enum.at(types, 1) == "java.lang.String", do: 1
    [use({:arg, 0}, :read, {:folder, glob})]
  end

  defp raw(@file_utils, name, _types, _info) when name in @utils_read,
    do: [use({:arg, 0}, :read, :path)]

  defp raw(@file_utils, name, _types, _info) when name in @utils_write,
    do: [use({:arg, 0}, :write, :path)]

  defp raw(@file_utils, name, _types, _info) when name in ~w(copyFile copyDirectory),
    do: [use({:arg, 0}, :read, :path), use({:arg, 1}, :write, :path)]

  defp raw(@file_utils, "moveFile", _types, _info),
    do: [use({:arg, 0}, :write, :path), use({:arg, 1}, :write, :path)]

  defp raw(@file_utils, "copyFileToDirectory", _types, _info),
    do: [use({:arg, 0}, :read, :path), use({:arg, 1}, :write, {:folder, nil})]

  defp raw(@file_utils, "moveFileToDirectory", _types, _info),
    do: [use({:arg, 0}, :write, :path), use({:arg, 1}, :write, {:folder, nil})]

  defp raw(@file_utils, name, _types, _info) when name in ~w(listFiles iterateFiles),
    do: [use({:arg, 0}, :read, {:folder, nil})]

  defp raw(@guava, name, _types, _info) when name in @guava_read,
    do: [use({:arg, 0}, :read, :path)]

  defp raw(@guava, name, _types, _info) when name in @guava_write,
    do: [use({:arg, 0}, :write, :path)]

  defp raw(@guava, "write", _types, _info), do: [use({:arg, 1}, :write, :path)]

  defp raw(@guava, "copy", _types, _info),
    do: [use({:arg, 0}, :read, :path), use({:arg, 1}, :write, :path)]

  defp raw(@guava, "move", _types, _info),
    do: [use({:arg, 0}, :write, :path), use({:arg, 1}, :write, :path)]

  defp raw(_class, _name, _types, _info), do: []

  # A channel writes with a writing option, and reads with READ or without
  # a writing option.
  defp by_options(info) do
    options =
      for {"java.nio.file.StandardOpenOption", name, _} <- info.fields,
          into: MapSet.new(),
          do: name

    write = Enum.any?(@writing_options, &MapSet.member?(options, &1))
    read = MapSet.member?(options, "READ") or not write

    Enum.filter(
      [read && use({:arg, 0}, :read, :path), write && use({:arg, 0}, :write, :path)],
      & &1
    )
  end

  defp use(where, access, form),
    do: %{where: where, access: access, form: form, types: @paths}
end
