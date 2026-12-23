# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMavenAnalyzer.AnalyzerTest do
  use ExUnit.Case, async: true

  import SdmapMavenAnalyzer.TestHelper

  alias SdmapMavenAnalyzer.{Analyzer, Connector}
  alias SdmapSdk.Element

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    write_project(dir)
    {:ok, acquisition} = Connector.acquire(source(dir))
    jars = for name <- ~w(api web), do: Element.new("artifact", "shop/" <> name, "artifact")
    %{input: input(acquisition, jars)}
  end

  test "says which module an artifact is, with its profiles", %{input: input} do
    assert Analyzer.applies?(input)
    {:ok, contribution} = Analyzer.analyze(input)
    assert Enum.map(contribution.enrichments, & &1.element) == Enum.map(input.elements, & &1.id)

    assert hd(contribution.enrichments).attributes == %{
             "maven" => %{
               "pom" => "api/pom.xml",
               "packaging" => "jar",
               "built" => true,
               "profiles" => [
                 %{
                   "id" => "dev",
                   "declared_in" => "pom.xml",
                   "activation" => %{"default" => true},
                   "changes" => [],
                   "applied" => true
                 },
                 %{
                   "id" => "nightly",
                   "declared_in" => "pom.xml",
                   "activation" => %{},
                   "changes" => ["modules"],
                   "applied" => false
                 }
               ]
             }
           }

    refute inspect(contribution, limit: :infinity) =~ "s3cret"
  end

  test "shows modules that were not built, with a warning if they should be", %{input: input} do
    {:ok, contribution} = Analyzer.analyze(input)
    assert [batch, core] = contribution.elements
    assert {batch.source, core.source} == {"shop/batch", "shop/core"}
    assert batch.attributes["maven"]["only_in_profiles"] == ["nightly"]

    assert %{name: "core 1", type: "artifact", attributes: attributes} = core
    assert %{"purl" => "pkg:maven/g/core@1", "maven" => %{"built" => false}} = attributes

    assert [%{code: :module_not_built, location: %{"source" => "shop/core"}}] =
             contribution.diagnostics
  end

  test "gives the same result in any order of its input", %{input: input} do
    shuffled = %{
      input
      | sources: Enum.reverse(input.sources),
        elements: Enum.reverse(input.elements)
    }

    assert Analyzer.analyze(shuffled) == Analyzer.analyze(input)
  end

  test "leaves out a module whose artifact could not be read", %{input: input} do
    {:ok, contribution} = Analyzer.analyze(%{input | elements: []})
    assert contribution.enrichments == []
    assert length(contribution.elements) == 2
  end

  describe "dependencies" do
    setup %{tmp_dir: dir} do
      # `web` gets the versions from a BOM in the repository.
      bom = "<type>pom</type><scope>import</scope>"
      managed = dependency("org.x", "a", "3") <> dependency("org.x", "b", "4")

      managed =
        "<dependencyManagement><dependencies>#{managed}</dependencies></dependencyManagement>"

      write_repository(dir, "org.x", "bom", "1", managed)

      dependencies =
        dependency("g", "api", "1") <>
          dependency("g", "api", "1", "<classifier>x</classifier><scope>provided</scope>") <>
          dependency("g", "core", "1", "<scope>runtime</scope>") <>
          dependency("org.x", "a") <>
          dependency("org.x", "c", "5", "<optional>true</optional>") <>
          dependency("org.x", "d") <>
          dependency("org.x", "t", "1", "<scope>test</scope>")

      write(
        dir,
        "web/pom.xml",
        module_pom("web", """
        <packaging>war</packaging><build><finalName>ROOT</finalName></build>
        <dependencyManagement><dependencies>
          #{dependency("org.x", "bom", "1", bom)}
        </dependencies></dependencyManagement>
        <dependencies>#{dependencies}</dependencies>
        <profiles><profile><id>pg</id><dependencies>
          #{dependency("org.x", "pg", "6")}
        </dependencies></profile></profiles>
        """)
      )

      {:ok, acquisition} = Connector.acquire(source(dir))
      [api, web] = for n <- ~w(api web), do: Element.new("artifact", "shop/" <> n, "artifact")

      [a, b, other] =
        for file <- ~w(a-3.jar b-4.jar other-1.jar) do
          path = "WEB-INF/lib/" <> file
          options = [parent: web.id, attributes: %{"path" => path}]
          Element.new("library", web.source, "path:" <> path, options)
        end

      input = input(acquisition, [api, web, a, b, other])
      {:ok, contribution} = Analyzer.analyze(input)
      %{input: input, contribution: contribution, api: api, web: web, a: a, b: b}
    end

    test "lead to the module, the bundled library or one that is not bundled", context do
      %{contribution: contribution, web: web} = context
      core = Enum.find(contribution.elements, &(&1.source == "shop/core"))
      libraries = for %{type: "library"} = e <- contribution.elements, into: %{}, do: {e.key, e}

      assert %{
               "pkg:maven/org.x/c@5" => %{name: "c 5", source: "shop/web"} = c,
               "pkg:maven/org.x/d" => d,
               "pkg:maven/org.x/pg@6" => pg
             } = libraries

      assert map_size(libraries) == 3
      assert c.parent == web.id
      assert %{"bundled" => false, "group" => "org.x", "version" => "5"} = c.attributes
      refute Map.has_key?(d.attributes, "version")

      assert Enum.all?(contribution.links, &(&1.type == "depends_on" and &1.from == web.id))

      assert Map.new(contribution.links, &{&1.to, &1.attributes}) == %{
               context.api.id => %{"scope" => "compile"},
               core.id => %{"scope" => "runtime"},
               context.a.id => %{"scope" => "compile"},
               c.id => %{"scope" => "compile", "optional" => true},
               d.id => %{"scope" => "compile"},
               pg.id => %{"scope" => "compile", "profiles" => ["pg"]}
             }

      assert [message] =
               for(%{code: :unknown_version} = w <- contribution.diagnostics, do: w.message)

      assert message =~ ~r/web\/pom.xml depends on .*: org.x:d$/
    end

    test "name the bundled libraries their file name fits", %{a: a, b: b} = context do
      named =
        for e <- context.contribution.enrichments, p = e.attributes["purl"], do: {e.element, p}

      assert Enum.sort(named) ==
               Enum.sort([{a.id, "pkg:maven/org.x/a@3"}, {b.id, "pkg:maven/org.x/b@4"}])
    end

    test "are the same in any order of the input", %{input: input, contribution: contribution} do
      shuffled = %{input | elements: Enum.reverse(input.elements)}
      assert Analyzer.analyze(shuffled) == {:ok, contribution}
    end
  end

  describe "what libraries need" do
    setup %{tmp_dir: dir} do
      needs = fn list -> "<dependencies>#{list}</dependencies>" end
      license = "<licenses><license><name>MIT</name><url>https://mit</url></license></licenses>"
      write_repository(dir, "org.x", "a", "1", license <> needs.(dependency("org.x", "b", "1")))
      write_repository(dir, "org.x", "b", "1", needs.(dependency("org.x", "c", "1")))
      write_repository(dir, "org.x", "c", "1", license)
      write(dir, "core/pom.xml", module_pom("core", needs.(dependency("org.x", "a", "1"))))

      write(
        dir,
        "web/pom.xml",
        module_pom("web", """
        <packaging>war</packaging><build><finalName>ROOT</finalName></build>
        #{needs.(dependency("g", "core", "1"))}
        """)
      )

      {:ok, acquisition} = Connector.acquire(source(dir))
      %{acquisition: acquisition, web: Element.new("artifact", "shop/web", "artifact")}
    end

    defp bundled(web, file, attributes \\ %{}) do
      path = "WEB-INF/lib/" <> file
      attributes = Map.put(attributes, "path", path)
      Element.new("library", web.source, "path:" <> path, parent: web.id, attributes: attributes)
    end

    test "is linked at the module that brings it", %{acquisition: acquisition, web: web} do
      {:ok, contribution} = Analyzer.analyze(input(acquisition, [web]))
      libraries = for %{type: "library"} = e <- contribution.elements, into: %{}, do: {e.name, e}
      assert %{"a 1" => a, "b 1" => b, "c 1" => c} = libraries
      assert map_size(libraries) == 3
      assert Enum.uniq(for e <- [a, b, c], do: e.source) == ["shop/core"]
      assert a.attributes["licenses"] == [%{"name" => "MIT", "url" => "https://mit"}]
      refute Map.has_key?(b.attributes, "licenses")

      links = MapSet.new(contribution.links, &{&1.from, &1.to})
      assert MapSet.subset?(MapSet.new([{a.id, b.id}, {b.id, c.id}]), links)
      assert MapSet.size(links) == 4
    end

    test "is linked between the bundled libraries, with a warning for other versions", context do
      %{acquisition: acquisition, web: web} = context
      coordinates = %{"group" => "org.x", "artifact" => "c", "version" => "2"}

      [core, a, c] =
        bundled =
        [bundled(web, "core-1.jar"), bundled(web, "a-1.jar"), bundled(web, "c.jar", coordinates)]

      {:ok, contribution} = Analyzer.analyze(input(acquisition, [web | bundled]))
      [b] = for %{type: "library", source: "shop/web"} = e <- contribution.elements, do: e
      assert %{name: "b 1", attributes: %{"bundled" => false}} = b

      in_web = for l <- contribution.links, l.from in [core.id, a.id, b.id], do: {l.from, l.to}
      assert Enum.sort(in_web) == Enum.sort([{core.id, a.id}, {a.id, b.id}, {b.id, c.id}])

      licensed = for e <- contribution.enrichments, e.attributes["licenses"], do: e.element
      assert licensed == [a.id]

      assert [message] =
               for(%{code: :other_version} = w <- contribution.diagnostics, do: w.message)

      assert message =~ ~r/web\/pom.xml .*: org.x:c 2 instead of 1$/
    end
  end

  test "has no options and needs a maven source", %{input: input} do
    assert Analyzer.validate_options(%{}) == :ok

    assert Analyzer.validate_options(%{"x" => 1}) ==
             {:error, [{"/x", "is not an option of the maven analyzer"}]}

    refute Analyzer.applies?(%{
             input
             | sources: Enum.reject(input.sources, &(&1.type == "maven"))
           })
  end
end
