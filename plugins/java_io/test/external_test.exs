# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.ExternalTest do
  # Counts function calls, so nothing else may run.
  use ExUnit.Case, async: false

  alias SdmapJavaIo.External
  alias SdmapSdk.{Analyzer.Input, Element, Link, Ui}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @s3 "com.amazonaws.services.s3.AmazonS3"

  defp unit(key, attributes \\ %{}),
    do: Element.new("unit", "app", key, name: key, attributes: attributes)

  # A method whose calls are `{key, line}`.
  defp method(class, name, calls) do
    nodes = for {key, line} <- calls, do: %{"kind" => "call", "method" => key, "line" => line}

    Element.new("function", "app", "#{class.key}##{name}()V",
      name: name,
      parent: class.id,
      attributes: %{"control_flow" => %{"nodes" => nodes}}
    )
  end

  defp input(elements, links \\ []),
    do: %Input{sources: [], read: nil, elements: elements, links: links, options: %{}}

  # The notes by the name of the method, each with its lines.
  defp notes(input) do
    names = Map.new(input.elements, &{&1.id, &1.name})
    {:ok, c} = External.analyze(input)
    assert {c.elements, c.links, c.diagnostics} == {[], [], []}

    for e <- c.enrichments, into: %{} do
      assert e.attributes["diagnostics"] == Ui.diagnostics(e.attributes["diagnostics"])

      {names[e.element],
       e.attributes["diagnostics"] |> Enum.group_by(& &1["detail"], & &1["line"])}
    end
  end

  test "names the calls of a library with one text for each class, in the order of the code" do
    store = unit("app.Store")

    calls = [
      {"#{@s3}#createBucket(Ljava/lang/String;)Lcom/amazonaws/services/s3/model/Bucket;", 9},
      {"#{@s3}#doesBucketExistV2(Ljava/lang/String;)Z", 4},
      {"java.net.URL#openStream()Ljava/io/InputStream;", 6},
      {"java.lang.String#trim()Ljava/lang/String;", 13}
    ]

    assert notes(input([store, method(store, "save", calls)])) == %{
             "save" => %{
               "calls `AmazonS3.doesBucketExistV2`, `AmazonS3.createBucket` (com.amazonaws.services.s3); the effects are not known" =>
                 [4, 9],
               "calls `URL.openStream` (java.net); the effects are not known" => [6]
             }
           }
  end

  test "names the library of each call, the class if it is in no package" do
    store = unit("app.Store")
    calls = [{"#{@s3}#listBuckets()Ljava/util/List;", 1}, {"Client#send()V", 2}]
    {:ok, c} = External.analyze(input([store, method(store, "save", calls)]))

    assert [%{attributes: %{"diagnostics" => found}}] = c.enrichments

    assert for(d <- found, do: {d["library"], d["detail"]}) == [
             {"com.amazonaws.services.s3",
              "calls `AmazonS3.listBuckets` (com.amazonaws.services.s3); the effects are not known"},
             {"Client", "calls `Client.send`; the effects are not known"}
           ]
  end

  test "a call at which another analyzer found something is known, one beside it is not" do
    store = unit("app.Store")
    delete = "#{@s3}#deleteObject(Ljava/lang/String;Ljava/lang/String;)V"
    save = method(store, "save", [{delete, 4}, {delete, 7}])

    file = Element.new("dataset", "app", "files:a", name: "a")

    link = Link.new("writes", save.id, file.id, %{"nodes" => [0], "lines" => [4]})

    assert %{"save" => found} = notes(input([store, save, file], [link]))
    assert Map.values(found) == [[7]]
  end

  test "a class of the map is no library, and the code of a bundled library is not looked at" do
    store = unit("app.Store")
    client = unit("lib.Client", %{"origin" => "lib"})
    key = "lib.Client#send(Ljava/lang/String;)V"
    other = "other.Api#send(Ljava/lang/String;)V"

    input =
      input([
        store,
        client,
        method(store, "save", [{key, 1}]),
        method(client, "send", [{other, 2}])
      ])

    refute External.applies?(input)
    assert notes(input) == %{}
  end

  test "a class of the map that could not be read has effects that are not known" do
    store = unit("app.Store")
    mailer = unit("app.Mailer", %{"unread" => "invalid_constant"})

    assert notes(input([store, mailer, method(store, "save", [{"app.Mailer#send()V", 1}])])) == %{
             "save" => %{"calls `Mailer.send` (app); the effects are not known" => [1]}
           }
  end

  test "the work grows with the calls" do
    app = fn n ->
      store = unit("app.Store")
      calls = for i <- 1..10, do: {"#{@s3}#m#{i}(Ljava/lang/String;I)V", i}
      input([store | for(i <- 1..n, do: method(store, "m#{i}", calls))])
    end

    [one, two] =
      for n <- [100, 200] do
        input = app.(n)

        SdmapTest.CallCount.total([External, SdmapJavaArchive.Outside, Enum], fn ->
          External.analyze(input)
        end)
      end

    assert two < 2.2 * one
  end
end
