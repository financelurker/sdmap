# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJar.ApplicationsTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  import SdmapJar.TestHelper

  alias SdmapJar.{Across, Analyzer, Handed, Kept, Lambdas}
  alias SdmapJavaArchive.{Concurrent, Endings, Hierarchy, Implied, Objects, Passed}

  @fixtures Path.expand("fixtures", __DIR__)
  @own "BOOT-INF/classes/"

  # The files of a JAR, its classes at the top.
  defp files(path) do
    {:ok, files} = :zip.unzip(File.read!(Path.join(@fixtures, path)), [:memory])
    for {name, content} <- files, do: {String.replace_prefix(to_string(name), @own, ""), content}
  end

  # An application of Spring Boot with the `files` that bundles the `jars`.
  defp application(files, jars) do
    own = for {name, content} <- files, do: {@own <> name, content}
    zip(own ++ for({name, bytes} <- jars, do: {"BOOT-INF/lib/#{name}.jar", bytes}))
  end

  defp analyze(sources) do
    {:ok, result} = Analyzer.analyze(inputs(sources))
    result
  end

  # The classes, methods and links between them, without the source of each.
  defp java(result) do
    java = for e <- result.elements, e.type in ["unit", "function"], into: %{}, do: {e.id, e}

    {java |> Map.values() |> Enum.map(&{&1.key, &1.name, &1.attributes}) |> Enum.sort(),
     for l <- result.links, from = java[l.from], to = java[l.to] do
       {l.type, from.key, to.key, l.attributes}
     end
     |> Enum.sort()}
  end

  # Lambdas, reflection, inner classes and calls through interfaces.
  for name <- ["events-app/events-app", "handed-app/handed-app", "copies/copies"] do
    test "#{name} says the same as one JAR and with half of its classes in another" do
      files = files(unquote(name) <> ".jar")
      outer = &(&1 |> String.replace_suffix(".class", "") |> String.split("$") |> hd())
      classes = for {name, _} <- files, Path.extname(name) == ".class", do: outer.(name)
      moved = classes |> Enum.uniq() |> Enum.sort() |> Enum.take_every(2) |> MapSet.new()
      {core, app} = Enum.split_with(files, fn {name, _} -> outer.(name) in moved end)

      whole = analyze([{"app", application(files, [])}])
      # Zipped once: the time in it would make two of them different JARs.
      core = zip(core)
      split = analyze([{"app", application(app, core: core)}, {"core", core}])
      assert java(split) == java(whole)

      for %{type: "unit", key: key, source: source} <- split.elements,
          not String.starts_with?(key, ["java.", "javax."]),
          do:
            assert(
              source ==
                if(outer.(String.replace(key, ".", "/")) in moved, do: "core", else: "app")
            )
    end
  end

  test "a JAR with a class that the application has too stays on its own" do
    core = files("modules/modules-core.jar")
    web = files("modules/modules-web.jar")
    jar = zip(core)
    app = {"app", application(web ++ core, core: jar)}
    result = analyze([app, {"core", jar}])

    units = for %{type: "unit"} = e <- result.elements, do: e
    own = for {name, _} <- core, Path.extname(name) == ".class", do: name

    for name <- own, key = name |> Path.rootname() |> String.replace("/", ".") do
      assert ["app", "core"] == for(%{key: ^key, source: s} <- units, do: s) |> Enum.sort()
    end
  end

  test "only the application that has changed is analyzed again" do
    {:ok, kept} = Agent.start_link(fn -> %{} end)

    # Keeps each result as the cache does, in the external term format.
    keep = fn key, make ->
      key = :erlang.term_to_binary(key, [:deterministic])

      bytes =
        Agent.get(kept, & &1[key]) ||
          tap(
            :erlang.term_to_binary(make.()),
            &Agent.update(kept, fn k -> Map.put(k, key, &1) end)
          )

      :erlang.binary_to_term(bytes, [:safe])
    end

    events = application(files("events-app/events-app.jar"), [])
    copies = files("copies/copies.jar")
    one = [{"events", events}, {"copies", application(copies, [])}]
    two = [{"events", events}, {"copies", application(tl(Enum.sort(copies)), [])}]

    for {sources, results} <- [{one, 2}, {one, 2}, {two, 3}] do
      assert Analyzer.analyze(%{inputs(sources) | keep: keep}) == {:ok, analyze(sources)}
      assert Agent.get(kept, &map_size/1) == results
    end
  end

  test "a problem in a bundled JAR is one of its source" do
    core = [{"p/Broken.class", "no class"} | files("modules/modules-core.jar")]
    core = zip(core)
    app = {"app", application(files("modules/modules-web.jar"), core: core)}

    assert [%{code: :invalid_class_file, location: %{"source" => "core"}}] =
             analyze([app, {"core", core}]).diagnostics
  end

  test "analyzing an application grows with the JARs that it bundles" do
    core = files("modules/modules-core.jar")

    jars = fn n ->
      for i <- 0..(n - 1) do
        rename = &:binary.replace(&1, "sdmap/modules", "sdmap/module#{i}", [:global])
        {"core#{i}", zip(for {n, content} <- core, do: {rename.(n), rename.(content)})}
      end
    end

    modules =
      [Analyzer, Across, Handed, Kept, Lambdas, Concurrent, Endings, Hierarchy, Implied] ++
        [Objects, Passed, SdmapSql, SdmapJavaArchive.Applications]

    count = fn n ->
      jars = jars.(n)
      app = {"app", application(files("modules/modules-web.jar"), jars)}
      SdmapTest.CallCount.total(modules, fn -> analyze([app | jars]) end)
    end

    {one, two} = {count.(4), count.(8)}
    assert two < 2.5 * one
  end
end
