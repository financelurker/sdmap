# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliSplitTest do
  @moduledoc """
  An application says the same, however its classes are spread over its JARs: each
  application of the fixtures is read as it is and with every second class in a JAR
  that it bundles, and the links of both maps are compared.
  """

  use ExUnit.Case, async: false

  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  @fixtures Path.expand("../../plugins/jar/test/fixtures", __DIR__)

  # What stands for the JARs themselves.
  @of_jars ~w(contains depends_on exports)

  # What is different in the other links, by application and cause: `-` is missing
  # in the split application and `+` is only there. An entry leaves with its cause.
  @known [
    # The aspect is at the classes: each JAR has a part of the package.
    {"aop-app",
     [
       "+intercepts LoggingAspect#time -> OrderService",
       "+intercepts LoggingAspect#time -> PaymentService",
       "-intercepts LoggingAspect#time -> io.sdmap.aop.service"
     ]}
  ]

  test "an application says the same as one JAR and as two", %{tmp_dir: dir} do
    differences =
      Path.join(@fixtures, "**/*.jar")
      |> Path.wildcard()
      |> Task.async_stream(&{Path.basename(&1, ".jar"), differences(&1, dir)}, timeout: :infinity)
      |> Enum.flat_map(fn {:ok, {name, found}} -> for d <- found, do: {name, d} end)

    known = for {name, all} <- @known, d <- all, do: {name, d}

    assert differences -- known == []
    # What no longer differs leaves the list.
    assert known -- differences == []
  end

  defp differences(jar, dir) do
    dir = Path.join(dir, Path.basename(jar, ".jar"))
    files = files(jar)
    whole = links(Path.join(dir, "whole"), %{"app" => zip(files)})
    split = links(Path.join(dir, "split"), split(files))

    Enum.map(whole -- split, &("-" <> text(&1))) ++ Enum.map(split -- whole, &("+" <> text(&1)))
  end

  # The link with the names of classes without packages and those of methods without types.
  defp text({type, from, to, runs}),
    do: String.trim_trailing("#{type} #{short(from)} -> #{short(to)} #{runs}")

  defp short(key) do
    key
    |> String.replace(~r/\(.*/, "")
    |> String.replace(~r/(?<![\w.])(?:[a-z]\w*\.)+(?=[A-Z][\w$]*(?:#|$))/, "")
  end

  # Where the layouts of an application have their classes and their libraries.
  @layouts [
    {"BOOT-INF/classes/", "BOOT-INF/lib/"},
    {"WEB-INF/classes/", "WEB-INF/lib/"}
  ]

  # The files of a JAR; one without a place for libraries is packaged by Spring Boot.
  defp files(jar) do
    {:ok, files} = jar |> String.to_charlist() |> :zip.unzip([:memory])
    files = for {name, content} <- files, do: {to_string(name), content}

    if layout(files),
      do: files,
      else: for({name, content} <- files, do: {in_boot(name), content})
  end

  defp in_boot("META-INF/" <> _ = name), do: name
  defp in_boot(name), do: "BOOT-INF/classes/" <> name

  defp layout(files) do
    Enum.find(@layouts, fn {classes, _libraries} ->
      Enum.any?(files, &String.starts_with?(elem(&1, 0), classes))
    end)
  end

  # Every second class, with those inside it, is in a JAR that the application has
  # where its layout has its libraries.
  defp split(files) do
    names = for {name, _} <- files, do: name
    {classes, libraries} = layout(files)
    outer = &(&1 |> String.split("$") |> hd() |> String.replace_suffix(".class", ""))
    class? = &(String.starts_with?(&1, classes) and String.ends_with?(&1, ".class"))
    all = for name <- names, class?.(name), uniq: true, do: outer.(name)
    moved = all |> Enum.sort() |> Enum.drop(1) |> Enum.take_every(2) |> MapSet.new()

    {core, app} =
      Enum.split_with(files, fn {name, _} -> class?.(name) and outer.(name) in moved end)

    core =
      zip(for {name, content} <- core, do: {String.replace_prefix(name, classes, ""), content})

    %{"app" => zip(app ++ [{libraries <> "core.jar", core}]), "core" => core}
  end

  defp zip(files) do
    files = for {name, content} <- files, do: {String.to_charlist(name), content}
    {:ok, {_, bytes}} = :zip.create(~c"a.jar", files, [:memory])
    bytes
  end

  # The links of the map of the JARs, by the keys of their ends.
  defp links(dir, jars) do
    File.mkdir_p!(dir)
    for {id, bytes} <- jars, do: File.write!(Path.join(dir, id <> ".jar"), bytes)

    sources =
      for {id, _} <- jars,
          do: %{
            "id" => id,
            "type" => "jar",
            "mode" => "refreshed",
            "options" => %{"path" => id <> ".jar"}
          }

    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "Split",
        "snapshot" => "snapshot",
        "sources" => sources,
        "outputs" => [%{"type" => "json", "path" => "out"}]
      })
    )

    {:ok, _} = SdmapCore.acquire(config, SdmapCli.plugins())
    {:ok, _config, map} = SdmapCore.build_map(config, SdmapCli.plugins(), cache: false)

    # A method that a class only inherits is one of the class if the other JAR has it.
    ends =
      for e <- map.elements,
          not is_map_key(e.attributes, "inherited"),
          into: %{},
          do: {e.id, name(e)}

    for l <- map.links,
        l.type not in @of_jars,
        is_map_key(ends, l.from) and is_map_key(ends, l.to),
        # Each JAR has the API of its own classes.
        l.type != "exposes" or not String.starts_with?(ends[l.to], "java "),
        uniq: true,
        do: link(l.type, ends[l.from], ends[l.to], l.attributes["runs"])
  end

  # Which of two contracts that match is first says nothing.
  defp link("matches", from, to, runs) when from > to, do: {"matches", to, from, runs}
  defp link(type, from, to, runs), do: {type, from, to, runs}

  # The key without the source that some hold.
  defp name(%{type: type, key: key}) when type in ["function", "unit"], do: key

  defp name(e),
    do: e.key |> String.split(" ") |> Enum.map_join(" ", &if(&1 == "core", do: "app", else: &1))
end
