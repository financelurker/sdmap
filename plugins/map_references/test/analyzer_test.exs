# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMapReferences.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapMapReferences.Analyzer
  alias SdmapSdk.Analyzer.{Contribution, Input, SnapshotSource}
  alias SdmapSdk.{Element, Link}

  @purl "pkg:maven/org.example/module@1.0.0"
  @sha String.duplicate("a", 64)
  @other_sha String.duplicate("b", 64)

  # The referring map: the product's artifact and the bundled module JAR.
  defp product(sha \\ @sha) do
    artifact = Element.new("artifact", "app", "app.jar")

    library =
      Element.new("library", "app", @purl,
        parent: artifact.id,
        attributes: %{"purl" => @purl, "sha256" => sha}
      )

    [artifact, library]
  end

  # The module's own map, as its json output writes it.
  defp module_map do
    artifact =
      Element.new("artifact", "jar", "module.jar",
        attributes: %{"purl" => @purl, "sha256" => @sha}
      )

    package = Element.new("namespace", "jar", "org.example.api", parent: artifact.id)

    api =
      Element.new("unit", "jar", "org.example.api.OwnerApi",
        parent: package.id,
        layers: ["java", "spring"],
        attributes: %{"kind" => "interface"}
      )

    impl = Element.new("unit", "jar", "org.example.api.Impl", parent: package.id)
    lib = Element.new("library", "jar", "pkg:maven/x/y@1", parent: artifact.id)

    elements = [artifact, package, api, impl, lib]

    links = [Link.new("references", impl.id, api.id), Link.new("references", impl.id, lib.id)]

    %{
      "spec_version" => SdmapSpec.version(),
      "name" => "Module",
      "sources" => [
        %{
          "id" => "jar",
          "type" => "jar",
          "mode" => "frozen",
          "snapshot" => String.duplicate("c", 64)
        }
      ],
      "analyzers" => [%{"type" => "jar", "version" => "0.0.0-dev", "status" => "ran"}],
      "elements" => elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1),
      "links" => links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)
    }
  end

  defp source(id, map, include \\ "reference") do
    bytes = %{
      "map" => if(is_binary(map), do: map, else: JSON.encode!(map)),
      "reference" => JSON.encode!(%{"include" => include, "path" => "../#{id}/sdmap/json"})
    }

    items =
      for {key, b} <- bytes,
          do: %{
            key: key,
            sha256: SdmapSpec.Id.digest(b),
            size: byte_size(b),
            origin: "x",
            revision: "r"
          }

    {%SnapshotSource{
       id: id,
       type: "sdmap",
       mode: :frozen,
       items: Enum.sort_by(items, & &1.key)
     }, bytes}
  end

  defp analyze(elements, sources) do
    contents = for {s, bytes} <- sources, {k, b} <- bytes, into: %{}, do: {{s.id, k}, b}

    input = %Input{
      sources: Enum.map(sources, &elem(&1, 0)),
      read: fn s, k -> {:ok, Map.fetch!(contents, {s, k})} end,
      elements: elements,
      links: [],
      options: %{}
    }

    {:ok, %Contribution{} = c} = Analyzer.analyze(input)
    c
  end

  test "records the reference on the matching library" do
    [_, library] = product()
    c = analyze(product(), [source("module", module_map())])

    assert c.elements == [] and c.links == [] and c.diagnostics == []
    assert [%{element: id, attributes: %{"map" => ref}}] = c.enrichments
    assert id == library.id

    assert ref == %{
             "name" => "Module",
             "spec_version" => SdmapSpec.version(),
             "purl" => @purl,
             "sha256" => @sha,
             "include" => "reference",
             "path" => "../module/sdmap/json"
           }
  end

  test "a bundled library says what the module's containers hold, a referenced one does not" do
    [_, library] = product()
    containers = %{"java.util.List" => %{"holds" => "many"}}

    map =
      update_in(module_map(), ["elements"], fn elements ->
        for e <- elements do
          if e["type"] == "artifact",
            do: put_in(e, ["attributes", "containers"], containers),
            else: e
        end
      end)

    found = fn include ->
      for %{attributes: %{"containers" => c}} = e <-
            analyze(product(), [source("module", map, include)]).enrichments,
          do: {e.element, c}
    end

    assert found.("bundle") == [{library.id, containers}]
    assert found.("reference") == []
  end

  test "bundles the elements below the artifact, with their origin and level" do
    [_, library] = product()
    map = module_map()
    c = analyze(product(), [source("module", map, "bundle")])

    assert c.diagnostics == []
    assert [%{attributes: %{"map" => %{"include" => "bundle"}}}] = c.enrichments

    by_key = Map.new(c.elements, &{&1.key, &1})

    assert by_key |> Map.keys() |> Enum.sort() ==
             [
               "org.example.api",
               "org.example.api.Impl",
               "org.example.api.OwnerApi",
               "pkg:maven/x/y@1"
             ]

    old = Map.new(map["elements"], &{&1["key"], &1})

    for e <- c.elements do
      assert e.source == "module"
      assert e.id == SdmapSpec.Id.element_id(e.type, "module", e.key)
      assert e.attributes["origin"] == %{"map" => "Module", "id" => old[e.key]["id"]}
    end

    assert by_key["org.example.api"].parent == library.id
    assert by_key["pkg:maven/x/y@1"].parent == library.id
    assert by_key["org.example.api.OwnerApi"].parent == by_key["org.example.api"].id
    assert by_key["org.example.api.OwnerApi"].layers == ["java", "spring"]
    assert by_key["org.example.api.OwnerApi"].attributes["kind"] == "interface"

    impl = by_key["org.example.api.Impl"].id

    assert Enum.sort_by(c.links, &Link.sort_key/1) ==
             Enum.sort_by(
               [
                 Link.new("references", impl, by_key["org.example.api.OwnerApi"].id),
                 Link.new("references", impl, by_key["pkg:maven/x/y@1"].id)
               ],
               &Link.sort_key/1
             )
  end

  test "provides every type of link that bundled Java code has" do
    map = module_map()
    [%{"from" => impl} | _] = map["links"]
    api = Enum.find(map["elements"], &(&1["key"] == "org.example.api.OwnerApi"))["id"]
    key = &"org.example.api.Impl##{&1}()V"
    [a, b] = for name <- ["a", "b"], do: Element.new("function", "jar", key.(name), parent: impl)
    copied = %{"fields" => [%{"from" => "id", "to" => "id"}], "methods" => []}

    links = [
      Link.new("copies", impl, api, copied)
      | for(type <- ~w(calls implements overrides references), do: Link.new(type, a.id, b.id))
    ]

    elements = Enum.sort_by(map["elements"] ++ Enum.map([a, b], &Element.to_json/1), & &1["id"])
    map = %{map | "elements" => elements, "links" => Enum.map(links, &Link.to_json/1)}
    c = analyze(product(), [source("module", map, "bundle")])
    types = c.links |> Enum.map(& &1.type) |> Enum.sort()

    assert c.diagnostics == []
    assert types == ~w(calls copies implements overrides references)
    assert types -- Analyzer.provides() == []
  end

  test "a map whose elements would get the same id is only referenced" do
    map = module_map()
    [artifact | _] = for e <- map["elements"], e["type"] == "artifact", do: e
    twin = Element.new("namespace", "other", "org.example.api", parent: artifact["id"])

    map = %{
      map
      | "sources" =>
          map["sources"] ++
            [
              %{
                "id" => "other",
                "type" => "jar",
                "mode" => "frozen",
                "snapshot" => String.duplicate("d", 64)
              }
            ],
        "elements" => Enum.sort_by(map["elements"] ++ [Element.to_json(twin)], & &1["id"])
    }

    c = analyze(product(), [source("module", map, "bundle")])
    assert [%{attributes: %{"map" => _}}] = c.enrichments
    assert c.elements == []
    assert [%{code: :not_bundled}] = c.diagnostics
  end

  test "a different digest does not match, and both sides are reported" do
    c = analyze(product(@other_sha), [source("module", module_map(), "bundle")])

    assert c.enrichments == [] and c.elements == []
    assert [%{severity: :warning, code: :no_matching_library, message: message}] = c.diagnostics
    assert message =~ @purl
    assert message =~ @sha
    assert message =~ @other_sha
  end

  test "the first source by id keeps a library that two maps match" do
    c = analyze(product(), [source("b", module_map()), source("a", module_map())])

    assert [%{attributes: %{"map" => %{"path" => "../a/sdmap/json"}}}] = c.enrichments
    assert [%{code: :library_already_referenced, location: %{"source" => "b"}}] = c.diagnostics
  end

  test "a broken or invalid map is a warning, not a failure" do
    invalid = Map.put(module_map(), "elements", [%{"id" => "x"}])

    c =
      analyze(product(), [
        source("broken", "{not json"),
        source("invalid", invalid)
      ])

    assert c.enrichments == []
    assert [%{code: :invalid_map}, %{code: :invalid_map, message: message}] = c.diagnostics
    assert message =~ "/elements/0"
  end

  property "the contribution does not depend on the order of the input" do
    sources = [source("module", module_map(), "bundle"), source("other", module_map())]
    expected = normalize(analyze(product(), sources))

    check all(
            elements <- StreamData.constant(product()) |> StreamData.map(&Enum.shuffle/1),
            order <- StreamData.constant(sources) |> StreamData.map(&Enum.shuffle/1)
          ) do
      assert normalize(analyze(elements, order)) == expected
    end
  end

  defp normalize(c) do
    %{
      elements: Enum.sort_by(c.elements, & &1.id),
      links: Enum.sort_by(c.links, &Link.sort_key/1),
      enrichments: Enum.sort_by(c.enrichments, & &1.element),
      diagnostics: Enum.sort_by(c.diagnostics, &{&1.code, &1.location})
    }
  end

  test "applies when there is an sdmap source" do
    {source, _} = source("module", module_map())
    input = %Input{sources: [source], read: nil, elements: [], links: [], options: %{}}
    assert Analyzer.applies?(input)
    refute Analyzer.applies?(%{input | sources: [%{source | type: "jar"}]})
  end

  test "has no options" do
    assert Analyzer.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = Analyzer.validate_options(%{"x" => 1})
  end
end
