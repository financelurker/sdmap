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
