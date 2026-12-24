# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Libraries do
  @moduledoc """
  Reads what is above a class that the map does not have, from the
  libraries that the archive bundles (`BOOT-INF/lib/*.jar`,
  `WEB-INF/lib/*.jar`).

  The map knows the classes of the application; a class of a library ends
  there (`ContextStartedEvent`), and so does what is above it
  (`ApplicationContextEvent`). `above/2` reads the super class and the
  interfaces from the class files in the libraries, level by level.

  The class files are only parsed; nothing is loaded or executed. The
  libraries are searched in the order of their names and the first one
  with a class counts, so the result does not depend on anything else. A
  library is opened only if its bytes name the folder of a class that is
  looked for. Classes of the JDK (`java.`) are never looked for, at most
  64 classes are read, and the libraries are gone through at most four
  times; what is above after that stays unknown.
  """

  alias SdmapJavaArchive.{ClassFile, Zip}

  @max_classes 64
  @max_rounds 4

  @doc """
  For each of the class `names`: the classes and interfaces above it, as
  far as the libraries of the archive (its bytes and its entries) show
  them, sorted.
  """
  @spec above(
          %{:bytes => binary(), :entries => [Zip.entry()], optional(atom()) => any()},
          [String.t()]
        ) :: %{String.t() => [String.t()]}
  def above(%{bytes: bytes, entries: entries}, names) do
    jars = for %{name: name} = e <- entries, name =~ ~r{^(BOOT|WEB)-INF/lib/[^/]+\.jar$}, do: e

    wanted = Enum.filter(names, &library?/1)
    direct = search(bytes, Enum.sort_by(jars, & &1.name), wanted, %{}, @max_rounds)
    Map.new(names, &{&1, direct |> closure([&1], []) |> List.delete(&1) |> Enum.sort()})
  end

  @doc "Whether a name may be a class of a library: a class, and none of the JDK."
  @spec library?(String.t()) :: boolean()
  def library?(name), do: not String.starts_with?(name, "java.") and not (name =~ "<")

  # Goes through the libraries for the wanted classes, then for what was
  # found above them and is not in the same library.
  defp search(_bytes, _jars, wanted, found, rounds) when wanted == [] or rounds == 0, do: found

  defp search(bytes, jars, wanted, found, rounds) do
    found = Enum.reduce(jars, found, &in_library(bytes, &1, wanted, &2))

    next =
      for {_name, types} <- found,
          t <- types,
          library?(t),
          not is_map_key(found, t),
          uniq: true,
          do: t

    search(bytes, jars, Enum.sort(next -- wanted), found, rounds - 1)
  end

  defp in_library(bytes, jar, wanted, found) do
    missing = Enum.reject(wanted, &is_map_key(found, &1))

    with [_ | _] <- missing,
         {:ok, library} <- Zip.read(bytes, jar),
         folders = missing |> Enum.map(&Path.dirname(file(&1))) |> Enum.uniq(),
         true <- Enum.any?(folders, &(:binary.match(library, &1 <> "/") != :nomatch)),
         {:ok, entries, _problems} <- Zip.entries(library) do
      by_name = Map.new(entries, &{&1.name, &1})
      Enum.reduce(missing, found, &read(library, by_name, &1, &2))
    else
      _ -> found
    end
  end

  # Reads a class of the library and, in the same library, what is above it.
  defp read(library, entries, name, found) do
    with false <- is_map_key(found, name) or map_size(found) >= @max_classes,
         %{} = entry <- entries[file(name)],
         {:ok, class} <- Zip.read(library, entry),
         {:ok, parsed} <- ClassFile.parse(class) do
      types = Enum.reject([parsed.super | parsed.interfaces], &is_nil/1)

      Enum.reduce(
        Enum.filter(types, &library?/1),
        Map.put(found, name, types),
        &read(library, entries, &1, &2)
      )
    else
      _ -> found
    end
  end

  defp file(name), do: String.replace(name, ".", "/") <> ".class"

  defp closure(_direct, [], seen), do: seen

  defp closure(direct, [name | rest], seen) do
    if name in seen,
      do: closure(direct, rest, seen),
      else: closure(direct, Map.get(direct, name, []) ++ rest, [name | seen])
  end
end
