# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.DepGraphTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapTools.DepGraph

  defp mix_exs(deps) do
    """
    defmodule X.MixProject do
      defp deps, do: [#{deps}]
      defp sdmap_dep(dir, requirement) do
        if System.get_env("SDMAP_HEX") == "1", do: requirement, else: [path: "../#{"#"}{dir}"]
      end
    end
    """
  end

  test "allows the documented direction" do
    sources = [
      {"spec", mix_exs("")},
      {"sdk", mix_exs(~s|{:sdmap_spec, sdmap_dep("spec", "~> 0.1")}|)},
      {"core", mix_exs(~s|{:sdmap_sdk, sdmap_dep("sdk", "~> 0.1")}|)},
      {"cli",
       mix_exs(
         ~s|{:sdmap_core, sdmap_dep("core", "~> 0.1")}, {:sdmap_jar, sdmap_dep("plugins/jar", "~> 0.1")}|
       )},
      {"plugins/git", mix_exs(~s|{:sdmap_sdk, sdmap_dep("sdk", "~> 0.1")}|)}
    ]

    assert DepGraph.check_sources(sources) == []
  end

  test "rejects an Apache-2.0 project depending on an AGPL-3.0-only project" do
    sources = [{"sdk", mix_exs(~s|{:sdmap_core, sdmap_dep("core", "~> 0.1")}|)}]
    assert DepGraph.check_sources(sources) == [{"sdk", {:forbidden_dep, "core"}}]
  end

  test "rejects the core depending on plugins" do
    sources = [{"core", mix_exs(~s|{:sdmap_jar, sdmap_dep("plugins/jar", "~> 0.1")}|)}]
    assert DepGraph.check_sources(sources) == [{"core", {:forbidden_dep, "plugins/jar"}}]
  end

  test "rejects plugins depending on the core" do
    sources = [{"plugins/git", mix_exs(~s|{:sdmap_core, sdmap_dep("core", "~> 0.1")}|)}]
    assert DepGraph.check_sources(sources) == [{"plugins/git", {:forbidden_dep, "core"}}]
  end

  test "plugins may use libraries; libraries use neither plugins nor the core" do
    sources = [
      {"plugins/spring",
       mix_exs(
         ~s|{:a, sdmap_dep("libs/java_archive", "~> 0.1")}, {:b, sdmap_dep("plugins/jar", "~> 0.1")}|
       )},
      {"libs/java_archive",
       mix_exs(~s|{:c, sdmap_dep("plugins/jar", "~> 0.1")}, {:d, sdmap_dep("core", "~> 0.1")}|)},
      {"libs/other", mix_exs(~s|{:e, sdmap_dep("spec", "~> 0.1")}|)}
    ]

    assert DepGraph.check_sources(sources) == [
             {"libs/java_archive", {:forbidden_dep, "core"}},
             {"libs/java_archive", {:forbidden_dep, "plugins/jar"}},
             {"plugins/spring", {:forbidden_dep, "plugins/jar"}}
           ]
  end

  test "libraries may use other libraries, but not in a circle" do
    sources = [
      {"libs/a", mix_exs(~s|{:b, sdmap_dep("libs/b", "~> 0.1")}|)},
      {"libs/b", mix_exs(~s|{:c, sdmap_dep("libs/c", "~> 0.1")}|)},
      {"libs/c", mix_exs(~s|{:a, sdmap_dep("libs/a", "~> 0.1")}|)},
      {"libs/d", mix_exs(~s|{:a, sdmap_dep("libs/a", "~> 0.1")}|)},
      {"libs/e", mix_exs(~s|{:spec, sdmap_dep("spec", "~> 0.1")}|)},
      {"libs/f", mix_exs(~s|{:e, sdmap_dep("libs/e", "~> 0.1")}|)}
    ]

    assert DepGraph.check_sources(sources) == [
             {"libs/a", {:dependency_cycle, ["libs/a", "libs/b", "libs/c", "libs/a"]}},
             {"libs/b", {:dependency_cycle, ["libs/b", "libs/c", "libs/a", "libs/b"]}},
             {"libs/c", {:dependency_cycle, ["libs/c", "libs/a", "libs/b", "libs/c"]}}
           ]

    assert DepGraph.check_sources([{"libs/x", mix_exs(~s|{:x, sdmap_dep("libs/x", "1")}|)}]) ==
             [{"libs/x", {:dependency_cycle, ["libs/x", "libs/x"]}}]
  end

  test "rejects dependencies that bypass sdmap_dep/2" do
    deps =
      ~s|{:a, path: "../core"}, {:b, git: "https://x"}, {:c, github: "x/c"}, {:d, sdmap_dep(d, "1")}|

    assert DepGraph.check_sources([{"core", mix_exs(deps)}]) == [
             {"core", :non_literal_sdmap_dep},
             {"core", {:literal_path, "../core"}},
             {"core", {:scm_dep, :git}},
             {"core", {:scm_dep, :github}}
           ]
  end

  test "reports unknown projects and syntax errors" do
    assert [{"web", :unknown_project}] = DepGraph.check_sources([{"web", mix_exs("")}])
    assert [{"core", {:syntax_error, _}}] = DepGraph.check_sources([{"core", "defmodule X do"}])
  end

  property "the report does not depend on the order of the projects" do
    sources = [
      {"sdk", mix_exs(~s|{:sdmap_core, sdmap_dep("core", "~> 0.1")}|)},
      {"spec", mix_exs(~s|{:sdmap_sdk, sdmap_dep("sdk", "~> 0.1")}|)},
      {"web", mix_exs("")}
    ]

    expected = DepGraph.check_sources(sources)

    check all(seed <- integer()) do
      shuffled = Enum.sort_by(sources, &:erlang.phash2({&1, seed}))
      assert DepGraph.check_sources(shuffled) == expected
    end
  end
end
