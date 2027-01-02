# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.LibraryTypes do
  @moduledoc """
  What the types of the bundled libraries declare that are above the classes of an application:
  the names of their methods, as `SdmapJavaArchive.Hierarchy.handed/3` asks for them. Of the
  libraries, only these class files are read, and none of their code.
  """

  alias SdmapJavaArchive.{ClassFile, Hierarchy, Zip}
  alias SdmapSdk.Parallel

  @doc """
  The library types above the `classes` of the `jars`, each with what it declares. `bundled` is
  the library that holds a class, by the name of the class. A type that no library holds, or
  whose file cannot be read, is left out.
  """
  @spec above([map()], [ClassFile.t()], %{String.t() => SdmapSdk.Element.t()}) ::
          Hierarchy.libraries()
  def above(jars, classes, bundled) do
    own = MapSet.new(classes, & &1.name)
    jars = Map.new(jars, &{&1.source.id, &1})

    types =
      for class <- classes,
          type <- [class.super | class.interfaces],
          type not in own,
          uniq: true,
          do: type

    read(types, bundled, {jars, %{}}, %{})
  end

  # The types of one level, then those directly above them.
  defp read(types, bundled, {jars, opened}, found) do
    by_library =
      types
      |> Enum.filter(&(is_map_key(bundled, &1) and not is_map_key(found, &1)))
      |> Enum.group_by(&bundled[&1].id)

    if by_library == %{} do
      found |> Enum.reject(&(elem(&1, 1) == nil)) |> Map.new()
    else
      opened =
        for {id, [type | _]} <- by_library, not is_map_key(opened, id), into: opened do
          {id, open(jars, bundled[type])}
        end

      level =
        by_library
        |> Enum.map(fn {id, types} -> {opened[id], types} end)
        |> Parallel.stream(fn {library, types} ->
          Enum.map(types, &{&1, declares(library, &1)})
        end)
        |> Enum.concat()

      above = for {_, %{above: above}} <- level, type <- above, uniq: true, do: type
      read(above, bundled, {jars, opened}, Map.merge(found, Map.new(level)))
    end
  end

  # The bytes of a library and its class files by name.
  defp open(jars, library) do
    jar = jars[library.source]

    with %{} = entry <- Enum.find(jar.entries, &(&1.name == library.attributes["path"])),
         {:ok, bytes} <- Zip.read(jar.bytes, entry),
         {:ok, entries, _problems} <- Zip.entries(bytes, jar.limits) do
      {bytes, Map.new(entries, &{&1.name, &1})}
    else
      _ -> {<<>>, %{}}
    end
  end

  defp declares({bytes, entries}, type) do
    with %{} = entry <- entries[String.replace(type, ".", "/") <> ".class"],
         {:ok, content} <- Zip.read(bytes, entry),
         {:ok, declared} <- ClassFile.declares(content) do
      declared
    else
      _ -> nil
    end
  end
end
