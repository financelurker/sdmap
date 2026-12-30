# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.LibrariesTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Zip
  alias SdmapSdk.Element
  alias SdmapSpring.{Events, Java, Libraries}

  # A class file with nothing but its name, its super class and its interfaces.
  defp class_file(name, super, interfaces \\ []) do
    names = [name, super | interfaces]

    pool =
      for {n, i} <- Enum.with_index(names), s = String.replace(n, ".", "/") do
        <<1, byte_size(s)::16, s::binary, 7, 2 * i + 1::16>>
      end

    IO.iodata_to_binary([
      <<0xCAFEBABE::32, 0::16, 52::16, 2 * length(names) + 1::16>>,
      pool,
      <<0x21::16, 2::16, 4::16, length(interfaces)::16>>,
      for(i <- 2..(length(names) - 1)//1, do: <<2 * i + 2::16>>),
      <<0::16, 0::16, 0::16>>
    ])
  end

  defp zip(files) do
    entries = for {name, content} <- files, do: {~c"#{name}", content}
    {:ok, {_name, bytes}} = :zip.create(~c"x.jar", entries, [:memory])
    bytes
  end

  defp library(classes) do
    zip(for {name, bytes} <- classes, do: {String.replace(name, ".", "/") <> ".class", bytes})
  end

  defp archive(files) do
    bytes = zip(files)
    {:ok, entries, _problems} = Zip.entries(bytes)
    %{bytes: bytes, entries: entries}
  end

  test "reads what is above a class from the libraries, level by level and across them" do
    context =
      library([
        {"lib.Started", class_file("lib.Started", "lib.ContextEvent", ["lib.Marker"])},
        {"lib.ContextEvent", class_file("lib.ContextEvent", "base.RootEvent")}
      ])

    base = library([{"base.RootEvent", class_file("base.RootEvent", "java.util.EventObject")}])
    later = library([{"lib.Started", class_file("lib.Started", "lib.Other")}])

    archive =
      archive([
        {"WEB-INF/lib/z-later.jar", later},
        {"BOOT-INF/lib/context.jar", context},
        {"BOOT-INF/lib/base.jar", base},
        {"BOOT-INF/lib/broken.jar", "lib/Started.class, but not an archive"},
        {"BOOT-INF/classes/lib/Started.class", class_file("lib.Started", "lib.Other")},
        {"lib/context.jar", later}
      ])

    assert Libraries.above(archive, ["lib.Started", "lib.Unknown", "java.util.EventObject"]) == %{
             "lib.Started" =>
               ~w(base.RootEvent java.util.EventObject lib.ContextEvent lib.Marker),
             "lib.Unknown" => [],
             "java.util.EventObject" => []
           }
  end

  test "a class file that does not parse, or a cycle above a class, ends the way up" do
    library =
      library([
        {"lib.A", class_file("lib.A", "lib.B")},
        {"lib.B", class_file("lib.B", "lib.A", ["lib.Broken"])},
        {"lib.Broken", "not a class file"}
      ])

    assert Libraries.above(archive([{"BOOT-INF/lib/a.jar", library}]), ["lib.A"]) ==
             %{"lib.A" => ~w(lib.B lib.Broken)}
  end

  describe "Events.with_libraries/4" do
    @listener %{"type" => "org.springframework.context.event.EventListener", "values" => %{}}

    defp java(listens_to) do
      artifact = Element.new("artifact", "app", "app")
      placed = Element.new("unit", "app", "app.Placed", attributes: %{"kind" => "class"})
      handler = Element.new("unit", "app", "app.Handler", attributes: %{"kind" => "class"})

      on =
        Element.new("function", "app", "app.Handler#on(L#{listens_to};)V",
          parent: handler.id,
          attributes: %{"kind" => "method", "access" => [], "annotations" => [@listener]}
        )

      java = Java.of(Java.base([artifact, placed, handler, on]), artifact)
      {java, Events.listeners(java, Java.classes(java))}
    end

    defp above(names) do
      send(self(), {:read, names})
      Map.new(names, &{&1, if(&1 == "lib.Started", do: ["lib.ContextEvent"], else: [])})
    end

    test "adds what the libraries show above the types outside the map" do
      {java, listeners} = java("lib/ContextEvent")

      supers = %{
        "lib.Started" => ["lib.Started"],
        "app.Placed" => ["app.Placed", "org.springframework.context.ApplicationEvent"]
      }

      assert Events.with_libraries(supers, java, listeners, &above/1) ==
               %{supers | "lib.Started" => ["lib.Started", "lib.ContextEvent"]}

      assert_received {:read, ["lib.Started"]}
    end

    test "reads nothing where no listener takes a type of a library" do
      supers = %{"lib.Started" => ["lib.Started"]}

      for type <- ["app/Placed", "org/springframework/context/ApplicationEvent"] do
        {java, listeners} = java(type)
        assert Events.with_libraries(supers, java, listeners, &above/1) == supers
      end

      {java, listeners} = java("lib/ContextEvent")
      supers = %{"app.Placed" => ["app.Placed", "java.lang.Record"]}
      assert Events.with_libraries(supers, java, listeners, &above/1) == supers
      refute_received {:read, _names}
    end
  end
end
