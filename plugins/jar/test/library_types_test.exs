# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJar.LibraryTypesTest do
  use ExUnit.Case, async: false

  alias SdmapJar.LibraryTypes
  alias SdmapJavaArchive.{ClassFile, Zip}

  @library Path.expand("fixtures/external/external-api.jar", __DIR__)
  @api "io.sdmap.ext.api."

  defp zip(files) do
    {:ok, {_name, bytes}} = :zip.create(~c"any.jar", files, [:memory])
    bytes
  end

  # An application with the libraries, and the library that holds each class.
  defp application(libraries) do
    bytes = zip(for {name, library} <- libraries, do: {to_charlist(name), library})
    {:ok, entries, []} = Zip.entries(bytes)
    jar = %{source: %{id: "app"}, bytes: bytes, entries: entries, limits: Zip.limits(%{})}

    bundled =
      for {path, library} <- libraries,
          {:ok, files, _} <- [Zip.entries(library)],
          %{name: name} <- files,
          String.ends_with?(name, ".class"),
          into: %{} do
        class = name |> String.replace_suffix(".class", "") |> String.replace("/", ".")
        {class, %{id: path, source: "app", attributes: %{"path" => path}}}
      end

    {[jar], bundled}
  end

  defp class(name, interfaces),
    do: %{name: name, super: "java.lang.Object", interfaces: interfaces}

  test "reads what the types above the classes declare, and those above them" do
    {jars, bundled} = application([{"lib/api.jar", File.read!(@library)}])
    classes = [class("app.Online", [@api <> "RefundGateway", "app.Own", "java.lang.Runnable"])]

    assert LibraryTypes.above(jars, classes, bundled) == %{
             (@api <> "RefundGateway") => %{
               above: ["java.lang.Object", @api <> "Gateway"],
               methods: MapSet.new([{"refund", 1}])
             },
             (@api <> "Gateway") => %{
               above: ["java.lang.Object"],
               methods: MapSet.new([{"charge", 1}])
             }
           }
  end

  test "leaves out a type whose file or library is broken" do
    libraries = [{"lib/a.jar", zip([{~c"a/A.class", "broken"}])}, {"lib/b.jar", "broken"}]
    {jars, bundled} = application(libraries)

    bundled =
      Map.put(bundled, "b.B", %{bundled["a.A"] | id: "b", attributes: %{"path" => "lib/b.jar"}})

    assert LibraryTypes.above(jars, [class("app.C", ["a.A", "b.B"])], bundled) == %{}
  end

  test "the work grows with the types above the classes" do
    count = fn n ->
      {:ok, files} = :zip.unzip(File.read!(@library), [:memory])
      {_, gateway} = Enum.find(files, &(elem(&1, 0) == ~c"io/sdmap/ext/api/Gateway.class"))
      files = for i <- 1..n, do: {~c"a/T#{i}.class", gateway}
      {jars, bundled} = application([{"lib/a.jar", zip(files)}])
      classes = for i <- 1..n, do: class("app.C#{i}", ["a.T#{i}"])

      SdmapTest.CallCount.total([LibraryTypes, ClassFile, Zip], fn ->
        assert map_size(LibraryTypes.above(jars, classes, bundled)) == n
      end)
    end

    assert count.(200) / count.(100) < 2.1
  end
end
