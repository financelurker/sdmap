# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapGrpcJava.AcrossJarsTest do
  # Not async: call counts would include other tests.
  use ExUnit.Case, async: false

  import SdmapGrpcJava.TestHelper, only: [app: 0, app_elements: 0]

  alias SdmapGrpcJava.{Analyzer, Fallback}
  alias SdmapJavaArchive.Applications
  alias SdmapSdk.Element

  @service "io.sdmap.grpc.app.GreeterService"

  # The gRPC app with its service in the JAR `core`, which the `hosts` bundle.
  defp split(hosts \\ ["app"]) do
    elements = app_elements()
    app = Enum.find(elements, &(&1.type == "artifact"))

    core = %{
      jar("core")
      | attributes: Map.merge(named("core"), Map.take(app.attributes, ["layout"]))
    }

    moved? = &(&1.key == @service or String.starts_with?(&1.key, @service <> "#"))

    elements =
      for e <- elements do
        cond do
          not moved?.(e) -> e
          e.type == "unit" -> %{e | source: "core", parent: core.id}
          true -> %{e | source: "core"}
        end
      end

    others = for host <- hosts -- ["app"], do: jar(host)
    libraries = for host <- hosts, do: library("core", host)
    input([core | others] ++ libraries ++ elements)
  end

  defp input(elements) do
    input = SdmapGrpcJava.TestHelper.input(app(), elements)
    [source] = input.sources
    jars = for %{type: "artifact", source: id} <- elements, do: %{source | id: id}
    %{input | sources: jars, read: fn _source, "artifact" -> {:ok, app()} end}
  end

  defp named(name), do: %{"group" => "io.sdmap", "artifact" => name, "version" => "1"}

  defp jar(name) do
    attributes = Map.put(named(name), "layout", "jar")
    Element.new("artifact", name, "artifact", name: name, attributes: attributes)
  end

  defp library(name, host) do
    parent = Element.new("artifact", host, "artifact").id
    options = [name: name, parent: parent, attributes: named(name)]
    Element.new("library", host, "pkg:maven/io.sdmap/#{name}@1", options)
  end

  # The links by the keys of their ends, and the source of each element with its key.
  defp analyzed(input) do
    {:ok, contribution} = Analyzer.analyze(input)
    all = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})

    links =
      for l <- contribution.links, do: {l.type, all[l.from].key, all[l.to].key, l.attributes}

    {Enum.sort(links), Map.new(contribution.elements, &{&1.key, &1.source}), contribution}
  end

  test "a service in another JAR than the server that registers it is found" do
    {whole, _sources, _contribution} = analyzed(input(app_elements()))
    {links, sources, contribution} = analyzed(split())
    assert links == whole
    assert Enum.any?(links, &match?({"exposes", @service <> "#" <> _, _, _}, &1))
    assert contribution.diagnostics == []

    # The service is in the JAR of its class, the setup in the application.
    assert sources["grpc " <> @service] == "core"
    assert sources["grpc_java server"] == "app"
  end

  test "a JAR that two applications bundle is analyzed on its own" do
    {links, _sources, _contribution} = analyzed(split(["app", "shop"]))
    refute Enum.any?(links, &match?({"exposes", _, _, _}, &1))
  end

  test "a bundled JAR that cannot be read is a warning" do
    input = split()
    read = fn source, _item -> if source == "core", do: {:ok, "no JAR"}, else: {:ok, app()} end
    {links, _sources, contribution} = analyzed(%{input | read: read})
    assert [%{code: :invalid_jar, location: %{"source" => "core"}}] = contribution.diagnostics
    assert Enum.any?(links, &match?({"requests", _, _, _}, &1))
  end

  test "a call that nothing links leads to what the application already has" do
    [app, core] = for source <- ~w(app core), do: jar(source)

    [first, second] =
      for {source, parent} <- [{"app", app}, {"core", core}] do
        requests = [%{"address" => "p.S/Get", "lines" => [1], "request" => "p.Q"}]
        attributes = %{"grpc" => %{"requests" => requests}}
        Element.new("function", source, "p.C#get()V", parent: parent.id, attributes: attributes)
      end

    message = Element.new("data_type", "core", SdmapSdk.Grpc.data_type_key("p.Q"))
    input = input([app, core, library("core", "app"), message, first, second])
    {:ok, contribution} = Fallback.analyze(input)
    assert [%{source: "app"} = operation] = contribution.elements

    assert Enum.sort(for l <- contribution.links, do: {l.type, l.from, l.to}) ==
             Enum.sort([
               {"requests", first.id, operation.id},
               {"requests", second.id, operation.id},
               {"carries", operation.id, message.id}
             ])
  end

  # `n` JARs that the application bundles, each with a method that calls a stub.
  defp with_jars(n) do
    more =
      for i <- 1..n do
        name = "small#{i}"
        requests = [%{"address" => "p.S#{i}/Get", "lines" => [1]}]
        attributes = %{"grpc" => %{"requests" => requests}}
        artifact = jar(name)
        options = [parent: artifact.id, attributes: attributes]
        [artifact, library(name, "app"), Element.new("function", name, "p.C#{i}#get()V", options)]
      end

    empty = zip([])
    input = input(List.flatten(more) ++ app_elements())
    %{input | read: fn source, _ -> {:ok, if(source == "app", do: app(), else: empty)} end}
  end

  defp zip(files) do
    {:ok, {_, bytes}} = :zip.create(~c"a.jar", files, [:memory])
    bytes
  end

  test "the work grows with the number of bundled JARs at most as fast" do
    modules = [Analyzer, Fallback, Applications, SdmapSpringConfig.Values, SdmapSql]

    [one, two] =
      for n <- [64, 128] do
        input = with_jars(n)

        SdmapTest.CallCount.total(modules, fn ->
          {:ok, %{diagnostics: []}} = Analyzer.analyze(input)
          {:ok, %{elements: elements}} = Fallback.analyze(input)
          assert length(elements) >= n
        end)
      end

    assert two < 2.2 * one
  end
end
