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
