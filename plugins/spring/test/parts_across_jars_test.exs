# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.PartsAcrossJarsTest do
  use ExUnit.Case, async: false

  import SdmapSpring.TestHelper

  alias SdmapJavaArchive.{Applications, Others}
  alias SdmapJavaFlow.Conditions
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpring.{Analyzer, Java, Scans, WebAspects, WebParts}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @web "io.sdmap.web."
  @boot "org.springframework.boot.autoconfigure.SpringBootApplication"
  @cleanup "io.sdmap.modules.web.Cleanup#"

  # The links by the keys of their ends.
  defp links(input) do
    {:ok, contribution} = Analyzer.analyze(input)
    keys = Map.new(input.elements ++ contribution.elements, &{&1.id, &1.key})
    for l <- contribution.links, do: {l.type, keys[l.from], keys[l.to], l.attributes}
  end

  test "a method has what it does with a repository and with a table's name in another module" do
    input = modules()
    member = Enum.find(input.elements, &(&1.key == "io.sdmap.modules.core.Member"))
    contract = Contract.attribute("data", "sql", "core", "member")
    key = Contract.key("sql", "core", "member")

    table =
      Element.new("dataset", "core", key, name: "member", attributes: %{"contract" => contract})

    maps = Link.new("maps", member.id, table.id, %{"fields" => []})
    input = %{input | elements: [table | input.elements], links: [maps | input.links]}

    found =
      for {type, @cleanup <> method, to, attributes} <- links(input),
          type in ~w(reads writes),
          do: {method |> String.split("(") |> hd(), type, to, attributes["runs"]}

    assert Enum.sort(found) == [
             {"load", "reads", "sql core member", nil},
             {"notices", "writes", "sql core notice", nil},
             {"reference", "reads", "sql core member", "possible"},
             {"store", "writes", "sql core member", nil},
             {"storeAll", "writes", "sql core member", "possible"}
           ]
  end

  # The web aspects app with some classes in a library that it bundles, and with
  # `change` made to each element.
  defp split(classes, change \\ & &1) do
    elements = Enum.map(web_aspects_app_elements(), change)
    app = Enum.find(elements, &(&1.type == "artifact"))
    named = %{"group" => "io.sdmap", "artifact" => "core", "version" => "1"}

    attributes = Map.put(named, "layout", app.attributes["layout"])
    core = Element.new("artifact", "core", "artifact", name: "core", attributes: attributes)
    options = [name: "core", parent: app.id, attributes: named]
    bundled = Element.new("library", "app", "pkg:maven/io.sdmap/core@1", options)

    moved = for name <- classes, do: @web <> name
    owner = &(&1.key |> String.split("#") |> hd())

    elements =
      for e <- elements do
        cond do
          e.type == "unit" and e.key in moved -> %{e | source: "core", parent: core.id}
          e.type == "function" and owner.(e) in moved -> %{e | source: "core"}
          true -> e
        end
      end

    input = web_aspects_app([core, bundled | elements])
    [source] = input.sources
    read = fn _source, item -> input.read.("app", item) end
    %{input | sources: [source, %{source | id: "core"}], read: read}
  end

  defp intercepts(input), do: Enum.sort(for {"intercepts", _, _, _} = l <- links(input), do: l)

  # Filters, interceptors, advice, resolvers and the classes that register them.
  @parts ~w(advice.ApiErrors advice.Envelope advice.GlobalErrors arguments.AccountResolver
            arguments.ArgumentConfig arguments.CurrentResolver arguments.OtherResolver
            arguments.PageResolver arguments.TenantResolver arguments.UserResolver
            arguments.ZoneConverter filters.ApiKeyFilter filters.AuditFilter filters.FilterConfig
            filters.LegacyFilter filters.RequestLogFilter interceptors.AdminInterceptor
            interceptors.TimingInterceptor interceptors.WebConfig)
  @controllers ~w(admin.AdminController api.OrderController api.ReturnsController
                  arguments.ArgumentController callbacks.StockController)

  test "what runs round endpoints is the same in one JAR and in two" do
    whole = intercepts(web_aspects_app())
    assert length(whole) > 50
    assert intercepts(split(@parts)) == whole
    assert intercepts(split(@controllers)) == whole
  end

  test "the handler that surely gets an exception may be in another JAR" do
    handled = fn input ->
      {:ok, contribution} = Analyzer.analyze(input)

      for %{attributes: %{"errors" => %{"handled_by" => _}}} = e <- contribution.enrichments,
          do: {e.element, e.attributes["errors"]}
    end

    # Without the resolver that may handle any exception before.
    unresolved = fn
      %{key: @web <> "callbacks.FirstResolver"} = e ->
        %{e | attributes: Map.delete(e.attributes, "interfaces")}

      e ->
        e
    end

    elements = Enum.map(web_aspects_app_elements(), unresolved)
    assert [_ | _] = whole = handled.(web_aspects_app(elements))
    assert handled.(split(@parts, unresolved)) == whole
  end

  # The input with more files in the library.
  defp with_files(input, files) do
    {:ok, app} = input.read.("app", "artifact")
    {:ok, entries} = :zip.unzip(app, [:memory])
    more = for {path, content} <- files, do: {~c"BOOT-INF/classes/" ++ path, content}
    {:ok, {_name, core}} = :zip.create(~c"core.jar", entries ++ more, [:memory])

    read = fn
      "core", "artifact" -> {:ok, core}
      source, item -> input.read.(source, item)
    end

    %{input | read: read}
  end

  test "what the analysis adds is in the JAR that it comes from" do
    added = fn input ->
      {:ok, contribution} = Analyzer.analyze(input)
      by_id = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})
      for e <- contribution.elements, do: assert(by_id[e.parent].source == e.source)
      for l <- contribution.links, do: assert(by_id[l.from] && by_id[l.to])
      for e <- contribution.enrichments, do: assert(by_id[e.element])
      for e <- contribution.elements, do: {e.type, e.key, e.source}
    end

    files = [{~c"application-core.properties", "only.core=1"}]
    whole = added.(web_aspects_app())
    split = @controllers |> split() |> with_files(files) |> added.()
    keys = &Enum.map(&1, fn {type, key, _source} -> {type, key} end)
    assert Enum.sort(keys.(split) -- keys.(whole)) == [{"config_property", "only.core"}]
    assert keys.(whole) -- keys.(split) == []

    core = for {type, key, "core"} <- split, do: {type, key}
    assert {"config_property", "only.core"} in core
    assert {"component", @web <> "api.OrderController"} in core
    assert Enum.count(core, &match?({"operation", _}, &1)) > 5
    refute {"component", @web <> "filters.RequestLogFilter"} in core
    assert {"component", @web <> "filters.RequestLogFilter", "app"} in split
  end

  # Whether the links from the methods of each class are sure.
  defp sure(input) do
    for {_, from, _, attributes} <- intercepts(input) do
      {from |> String.split("#") |> hd() |> String.replace_prefix(@web, ""),
       attributes["heuristic"] != true}
    end
    |> Enum.uniq()
  end

  test "a filter or an advice that the application may not have only may run" do
    parts = ~w(filters.RequestLogFilter advice.GlobalErrors)
    of_parts = fn input -> for {name, sure?} <- sure(input), name in parts, do: sure? end
    assert of_parts.(split(parts)) == [true, true]

    # The application scans other packages than those of the library.
    scans = fn packages ->
      fn
        %{key: @web <> "WebApplication", type: "unit"} = e ->
          annotation = %{"type" => @boot, "values" => %{"scanBasePackages" => packages}}
          others = Enum.reject(e.attributes["annotations"], &(&1["type"] == @boot))
          put_in(e.attributes["annotations"], [annotation | others])

        e ->
          e
      end
    end

    assert of_parts.(split(parts, scans.(["io.sdmap.other"]))) == [false, false]

    assert of_parts.(split(parts, scans.(["io.sdmap.other", "io.sdmap.web.advice"]))) == [
             true,
             false
           ]

    # The advice is a bean only under a condition.
    conditional = fn
      %{key: @web <> "advice.GlobalErrors", type: "unit"} = e ->
        condition = %{"type" => "org.springframework.context.annotation.Profile", "values" => %{}}
        update_in(e.attributes["annotations"], &[condition | &1])

      e ->
        e
    end

    assert of_parts.(split(parts, conditional)) == [false, true]
  end

  test "a class that the application does not scan is surely there if a starter configures it" do
    unscanned = fn
      %{key: @web <> "WebApplication", type: "unit"} = e ->
        put_in(e.attributes["annotations"], [
          %{"type" => @boot, "values" => %{"scanBasePackages" => ["io.sdmap.other"]}}
        ])

      e ->
        e
    end

    parts = ~w(filters.RequestLogFilter advice.GlobalErrors)
    input = split(parts, unscanned)
    of_parts = fn input -> for {name, sure?} <- sure(input), name in parts, do: {name, sure?} end
    assert Enum.all?(of_parts.(input), &match?({_name, false}, &1))

    boot = "org.springframework.boot.autoconfigure."

    for {path, content} <- [
          {"META-INF/spring/#{boot}AutoConfiguration.imports",
           "# Ours\n#{@web}filters.RequestLogFilter # the log\n"},
          {"META-INF/spring.factories",
           "#{boot}EnableAutoConfiguration=x.Other,\\\n  #{@web}filters.RequestLogFilter\n"}
        ] do
      found = input |> with_files([{to_charlist(path), content}]) |> of_parts.() |> Map.new()
      assert found == %{"advice.GlobalErrors" => false, "filters.RequestLogFilter" => true}, path
    end
  end

  test "a configuration that is found may scan and import further classes" do
    one = &%{key: &1, packages: &2, imports: &3}

    reach =
      Scans.reach([one.("app.Main", ["app."], ["lib.Config"])], [
        one.("lib.Config", ["lib.web."], []),
        one.("lib.web.More$Inner", [], ["far.Last"]),
        # Each names the other.
        one.("far.Last", [], ["lib.Config"]),
        one.("lost.Config", ["lost."], [])
      ])

    there = ~w(app.a.X lib.Config lib.Config$Part lib.web.X far.Last)
    assert Enum.filter(there ++ ~w(application.X lib.X lost.X), &Scans.there?(reach, &1)) == there
  end

  test "a bean of a class that the application may not have is possible" do
    unit = &Element.new("unit", "core", &1, attributes: %{"annotations" => []})
    java = %{Java.base([]).java | absent: MapSet.new(["x.Lost"])}
    assert Conditions.of(java, unit.("x.Found")) == []
    assert [_lost] = Conditions.of(java, unit.("x.Lost"))
  end

  test "the class of another JAR counts, not what a JAR names of it" do
    named = %Element{Element.new("unit", "a", "x.Lib") | attributes: %{"kind" => "class"}}
    real = Element.new("unit", "b", "x.Lib", attributes: %{"major_version" => 65})
    [a, b] = for id <- ~w(a b), do: Element.new("artifact", id, "artifact", name: id)
    base = Java.base([a, b, named, real], ["a", "b"])
    assert Java.of(base, [a, b]).classes == %{"x.Lib" => real}
    assert Java.of(base, [a]).types["x.Lib"] == real
  end

  test "what one of two applications has only may run for the endpoints that both bundle" do
    input = split(@controllers)
    assert {"filters.RequestLogFilter", true} in sure(input)

    library = Enum.find(input.elements, &(&1.type == "library" and &1.name == "core"))
    app = Enum.find(input.elements, &(&1.type == "artifact" and &1.source == "app"))

    other =
      Element.new("artifact", "other", "artifact", name: "other", attributes: app.attributes)

    bundled =
      Element.new("library", "other", library.key,
        name: "core",
        parent: other.id,
        attributes: library.attributes
      )

    [source | _] = input.sources
    sources = [%{source | id: "other"} | input.sources]
    both = %{input | elements: [other, bundled | input.elements], sources: sources}
    links = sure(both)

    assert {"filters.RequestLogFilter", false} in links
    refute {"filters.RequestLogFilter", true} in links
  end

  # How often the analysis of the web aspects app calls the functions that look for
  # what runs round endpoints, with `n` more libraries that it bundles.
  defp calls(n) do
    input = split(@controllers)
    library = Enum.find(input.elements, &(&1.type == "library" and &1.name == "core"))
    [source | _] = input.sources

    more =
      for i <- 1..n do
        id = "small#{i}"
        named = %{"group" => "io.sdmap", "artifact" => id, "version" => "1"}

        [
          Element.new("artifact", id, "artifact", name: id, attributes: named),
          Element.new("library", "app", "pkg:maven/io.sdmap/#{id}@1",
            name: id,
            parent: library.parent,
            attributes: named
          )
        ]
      end

    sources = for(i <- 1..n, do: %{source | id: "small#{i}"}) ++ input.sources
    input = %{input | elements: List.flatten(more) ++ input.elements, sources: sources}
    modules = [WebAspects, WebParts, Others, Scans, Applications, Conditions]
    SdmapTest.CallCount.total(modules, fn -> assert length(intercepts(input)) > 50 end)
  end

  # How often the analysis calls the functions of the modules if each of `n` libraries
  # has a bean and a configuration that imports the bean of the next one.
  defp calls_with_beans(n) do
    input = split(@controllers)
    library = Enum.find(input.elements, &(&1.type == "library" and &1.name == "core"))
    app = Enum.find(input.elements, &(&1.key == @web <> "WebApplication"))
    import_of = &%{"type" => "org.springframework.context.annotation.Import", "values" => &1}
    named = &%{"class" => "small#{&1}.Bean"}

    more =
      for i <- 1..n do
        id = "small#{i}"
        attributes = %{"group" => "io.sdmap", "artifact" => id, "version" => "1"}
        options = [name: id, parent: library.parent, attributes: attributes]
        artifact = Element.new("artifact", id, "artifact", name: id, attributes: attributes)
        imports = import_of.(%{"value" => [named.(rem(i, n) + 1)]})
        component = %{"type" => "org.springframework.stereotype.Component", "values" => %{}}
        found = Map.put(app.attributes, "annotations", [component, imports])
        bean = Element.new("unit", id, id <> ".Bean", parent: artifact.id, attributes: found)
        [artifact, bean, Element.new("library", "app", "pkg:maven/io.sdmap/#{id}@1", options)]
      end

    first = import_of.(%{"value" => [named.(1)]})
    app = update_in(app.attributes["annotations"], &[first | &1])
    elements = Enum.map(input.elements, &if(&1.id == app.id, do: app, else: &1))
    [source | _] = input.sources
    sources = for(i <- 1..n, do: %{source | id: "small#{i}"}) ++ input.sources
    input = %{input | elements: List.flatten(more) ++ elements, sources: sources}
    modules = [Analyzer, Java, Scans, Applications, Conditions, WebParts, WebAspects]

    SdmapTest.CallCount.total(modules, fn ->
      {:ok, contribution} = Analyzer.analyze(input)
      beans = for %{type: "component", source: "small" <> _} = e <- contribution.elements, do: e
      assert length(beans) == n
    end)
  end

  test "the work grows with the number of libraries at most as fast" do
    assert calls_with_beans(128) / calls_with_beans(64) < 2.2
  end

  test "more libraries do not repeat the search for what runs round endpoints" do
    assert calls(16) / calls(8) < 1.2
  end
end
