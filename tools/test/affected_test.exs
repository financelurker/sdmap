# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.AffectedTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapTools.Affected

  @projects [
    "cli",
    "core",
    "libs/js",
    "plugins/html",
    "plugins/jar",
    "plugins/spring",
    "sdk",
    "spec"
  ]

  defp mix_exs(deps) do
    calls = Enum.map_join(deps, ", ", &~s|{:x, sdmap_dep("#{&1}", "~> 0.1")}|)

    """
    defmodule X.MixProject do
      defp deps, do: [#{calls}]
    end
    """
  end

  defp graph(test_sources \\ []) do
    mix_exs = %{
      "spec" => mix_exs([]),
      "sdk" => mix_exs(["spec"]),
      "core" => mix_exs(["spec", "sdk"]),
      "libs/js" => mix_exs(["sdk"]),
      "plugins/html" => mix_exs(["sdk", "libs/js"]),
      "plugins/jar" => mix_exs(["sdk"]),
      "plugins/spring" => mix_exs(["sdk"]),
      "cli" => mix_exs(["core", "plugins/html", "plugins/jar", "plugins/spring"])
    }

    Affected.graph(@projects, mix_exs, test_sources)
  end

  test "a change in a project affects it and the projects that depend on it" do
    assert Affected.affected(["libs/js/lib/parser.ex"], @projects, graph()) ==
             %{projects: ["cli", "libs/js", "plugins/html"], outside: []}
  end

  test "a change in the spec affects every project that reaches it" do
    assert Affected.affected(["spec/priv/schemas/map.schema.json"], @projects, graph()).projects ==
             Enum.sort(@projects)
  end

  test "a test that reads another project's files makes it use that project" do
    test_sources = [
      {"plugins/spring/test/analyzer_test.exs",
       ~s|@jar Path.expand("../../jar/test/fixtures/sample-app.jar", __DIR__)|}
    ]

    assert Affected.affected(["plugins/jar/test/fixtures/sample-app.jar"], @projects, graph()).projects ==
             ["cli", "plugins/jar"]

    assert Affected.affected(
             ["plugins/jar/test/fixtures/sample-app.jar"],
             @projects,
             graph(test_sources)
           ).projects == ["cli", "plugins/jar", "plugins/spring"]
  end

  test "interpolated paths and paths into the own project add no edge" do
    test_sources = [
      {"plugins/spring/test/a_test.exs", ~S|Path.expand("../../#{p}/test/x", __DIR__)|},
      {"plugins/spring/test/b_test.exs", ~S|Path.expand("../fixtures/x", __DIR__)|}
    ]

    assert graph(test_sources)["plugins/spring"] == ["sdk"]
  end

  test "files outside every project are listed apart and affect no project" do
    assert Affected.affected(["docs/concepts.md", ".github/workflows/ci.yml"], @projects, graph()) ==
             %{projects: [], outside: [".github/workflows/ci.yml", "docs/concepts.md"]}
  end

  test "a change of the tool versions affects every project" do
    assert Affected.affected([".tool-versions"], @projects, graph()).projects ==
             Enum.sort(@projects)
  end

  test "a file belongs to the most deeply nested project that holds it" do
    projects = ["plugins/jar", "plugins/jar_extra"]
    assert Affected.project_of("plugins/jar_extra/lib/x.ex", projects) == "plugins/jar_extra"
    assert Affected.project_of("plugins/jar/lib/x.ex", projects) == "plugins/jar"
    assert Affected.project_of("plugins/README.md", projects) == nil
  end

  property "the order of the changed files and projects does not matter" do
    files = [
      "libs/js/lib/a.ex",
      "plugins/jar/lib/b.ex",
      "docs/c.md",
      "core/lib/d.ex",
      "README.md"
    ]

    n = length(@projects)

    check all(
            changed <- StreamData.list_of(StreamData.member_of(files)),
            keys <- StreamData.list_of(StreamData.integer(), length: n)
          ) do
      projects = keys |> Enum.zip(@projects) |> Enum.sort() |> Enum.map(&elem(&1, 1))

      assert Affected.affected(changed, projects, graph()) ==
               Affected.affected(Enum.sort(changed), @projects, graph())
    end
  end
end
