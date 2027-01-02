# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.LibrariesTest do
  use ExUnit.Case, async: true

  import SdmapBeamAnalyzer.TestHelper

  alias SdmapBeamAnalyzer.Analyzer
  alias SdmapBeamAnalyzer.Project.{MixFile, RebarFile}

  doctest SdmapBeamAnalyzer.Project.Package

  @mix """
  defmodule Greeter.MixProject do
    use Mix.Project
    @version "0.1.0"

    def project do
      [app: :greeter, version: @version, deps: deps(Mix.env()), package: package(), releases: releases()]
    end

    defp package, do: [licenses: ["MIT", "Apache-2.0"]]
    defp releases, do: [sample: [applications: [counter: :permanent]], other: []]

    defp deps(:prod), do: [{:counter, "~> 0.2"}]

    defp deps(_) do
      if System.get_env("CI") do
        [{:junit, "~> 3.0", only: :test}]
      else
        []
      end ++
        [
          {:counter, "~> 0.2"},
          {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
          {:esbuild, "~> 0.8", runtime: false},
          {:watch, "~> 1.0", runtime: Mix.env() == :dev},
          {:tool, git: "https://github.com/acme/tool.git", only: :dev},
          {:sibling, path: "../sibling", only: :test}
        ]
    end
  end
  """

  @lock """
  %{
    "bunt": {:hex, :bunt, "1.0.0", "aa", [:mix], [], "hexpm", "bb"},
    "counter": {:hex, :counter_beam, "0.2.0", "aa", [:rebar3], [{:credo, "~> 1.0", [hex: :credo, repo: "hexpm", optional: true]}], "hexpm", "bb"},
    "credo": {:hex, :credo, "1.7.19", "aa", [:mix], [{:bunt, "~> 1.0", [hex: :bunt, repo: "hexpm", optional: false]}], "hexpm", "bb"},
    "esbuild": {:hex, :esbuild, "0.8.1", "aa", [:mix], [], "hexpm:acme", "bb"},
    "stale": {:hex, :stale, "1.0.0", "aa", [:mix], [], "hexpm", "bb"},
    "tool": {:git, "https://github.com/acme/tool.git", "1f2e3d", []},
    "watch": {:hex, :watch, "1.0.2", "aa", [:mix], [], "internal", "bb"},
  }
  """

  defp analyze(files) do
    {:ok, c} = Analyzer.analyze(input(files(release()), Map.merge(code(), files)))
    c
  end

  defp library(c, name),
    do: Enum.find(c.elements, &(&1.type == "library" and &1.attributes["application"] == name))

  defp links(c) do
    names = Map.new(c.elements, &{&1.id, &1.attributes["application"] || &1.type})

    for %{type: "depends_on", attributes: %{} = a} = l <- c.links,
        map_size(a) > 0,
        do: {names[l.from], names[l.to], a["scope"], a["optional"]}
  end

  defp warnings(c), do: for(d <- c.diagnostics, do: {d.code, d.message})

  test "the project says where libraries come from and what only development needs" do
    metadata =
      ~s|{<<"app">>,<<"counter">>}.\n{<<"version">>,<<"0.2.0">>}.\n| <>
        ~s|{<<"licenses">>,[<<"BSD-3-Clause">>]}.\n|

    c =
      analyze(%{
        "mix.exs" => @mix,
        "mix.lock" => @lock,
        "deps/counter/hex_metadata.config" => metadata
      })

    assert %{"project" => project} = Enum.find(c.elements, &(&1.type == "artifact")).attributes

    assert project == %{
             "defined_in" => "mix.exs",
             "applications" => ["greeter"],
             "releases" => ["other", "sample"]
           }

    assert %{
             "defined_in" => "mix.exs",
             "licenses" => [%{"name" => "MIT"}, %{"name" => "Apache-2.0"}]
           } =
             library(c, "greeter").attributes

    assert %{"purl" => "pkg:hex/counter_beam@0.2.0", "licenses" => [%{"name" => "BSD-3-Clause"}]} =
             library(c, "counter").attributes

    refute library(c, "kernel").attributes["purl"]

    further =
      for %{attributes: %{"bundled" => false} = a} = e <- c.elements,
          do: {e.name, a["purl"], a["development"]}

    assert Enum.sort(further) == [
             {"bunt 1.0.0", "pkg:hex/bunt@1.0.0", true},
             {"credo 1.7.19", "pkg:hex/credo@1.7.19", true},
             {"esbuild 0.8.1", "pkg:hex/acme/esbuild@0.8.1", nil},
             {"tool", "pkg:github/acme/tool@1f2e3d", true},
             {"watch 1.0.2", nil, nil}
           ]

    assert Enum.sort(links(c)) == [
             {"counter", "credo", "runtime", true},
             {"credo", "bunt", "runtime", nil},
             {"greeter", "credo", "development", nil},
             {"greeter", "esbuild", "build", nil},
             {"greeter", "tool", "development", nil}
           ]

    assert warnings(c) == [
             unknown_library:
               "mix.exs names 1 libraries that are neither in the release nor in a lock file, " <>
                 "the first is junit; the map does not show them"
           ]
  end

  test "another version than in the release gives a warning and no package" do
    lock = String.replace(@lock, ~s|"0.2.0"|, ~s|"0.3.0"|)
    c = analyze(%{"mix.exs" => @mix, "mix.lock" => lock})
    refute library(c, "counter").attributes["purl"]
    assert library(c, "counter").attributes["version"] == "0.2.0"

    assert "1 applications have another version in the project than in the release, the first is " <>
             "counter (0.3.0 in the project, 0.2.0 in the release)" <> _ =
             warnings(c)[:other_version]
  end

  test "an umbrella has applications below it and one lock file" do
    root = """
    defmodule Root do
      def project, do: [apps_path: "apps", deps: [{:credo, "~> 1.7", only: :dev}], releases: [sample: []]]
    end
    """

    counter =
      ~s|defmodule C do\n  def project, do: [app: :counter, version: "0.2.0", deps: [{:tool, "1.0", only: :test}]]\nend|

    c =
      analyze(%{
        "mix.exs" => root,
        "mix.lock" => @lock,
        "apps/greeter/mix.exs" => @mix,
        "apps/counter/mix.exs" => counter,
        "other/mix.exs" => root
      })

    assert Enum.find(c.elements, &(&1.type == "artifact")).attributes["project"] == %{
             "defined_in" => "mix.exs",
             "applications" => ["counter", "greeter"],
             "releases" => ["sample"]
           }

    assert {"artifact", "credo", "development", nil} in links(c)
    assert {"counter", "tool", "development", nil} in links(c)
    # An application of the project is not a package.
    refute library(c, "counter").attributes["purl"]
    assert length(Enum.filter(c.elements, &(&1.attributes["application"] == "credo"))) == 1
  end

  test "reads a project of Rebar" do
    config = """
    {deps, [{counter, "0.2.0"}, {lager, {git, "https://git.example.org/lager", {tag, "3"}}}]}.
    {project_plugins, [rebar3_hex]}.
    {relx, [{release, {sample, "0.1.0"}, [greeter]}]}.
    {profiles, [{test, [{deps, [meck, {proper, "1.4", {pkg, proper_x}}, {"no", 1}]}]}]}.
    """

    lock = """
    {"1.2.0",
    [{<<"counter">>,{pkg,<<"counter_beam">>,<<"0.2.0">>},0},
     {<<"inner">>,{pkg,<<"inner">>,<<"1.0.0">>},1},
     {<<"lager">>,{git,"https://git.example.org/lager",{ref,"1f2e"}},0}]}.
    [{pkg_hash,[{<<"counter">>, <<"00">>}]}].
    """

    c =
      analyze(%{
        "rebar.config" => config,
        "rebar.lock" => lock,
        "src/greeter.app.src" => ~s|{application, greeter, [{vsn, git}, {licenses, ["ISC"]}]}.|
      })

    assert library(c, "greeter").attributes["licenses"] == [%{"name" => "ISC"}]
    assert library(c, "greeter").attributes["defined_in"] == "rebar.config"
    assert library(c, "counter").attributes["purl"] == "pkg:hex/counter_beam@0.2.0"

    assert Enum.sort(links(c)) == [
             {"greeter", "lager", "runtime", nil},
             {"greeter", "meck", "development", nil},
             {"greeter", "proper", "development", nil},
             {"greeter", "rebar3_hex", "development", nil}
           ]

    assert library(c, "proper").key == "pkg:hex/proper_x"
    assert library(c, "inner").attributes["version"] == "1.0.0"
    assert warnings(c) == []
  end

  test "a file that cannot be read gives a warning, and the map does without it" do
    c =
      analyze(%{
        "mix.exs" => "defmodule do",
        "mix.lock" => <<255>>,
        "rebar.config" => "{deps, [A]}.",
        "rebar.lock" => "{",
        "src/x.app.src" => "x.",
        "hex_metadata.config" => "}"
      })

    assert length(c.diagnostics) == 6
    assert Enum.all?(c.diagnostics, &(&1.code == :unreadable_project_file))
    assert links(c) == []

    for text <- ["", "1", "%{}", "def project, do: project()", "[app: [[", "%{a: {:hex}}"] do
      assert match?({tag, _} when tag in [:ok, :error], MixFile.project(text))
      assert match?({tag, _} when tag in [:ok, :error], MixFile.lock(text))
      assert match?({tag, _} when tag in [:ok, :error], RebarFile.lock(text))
    end
  end

  test "functions that call each other are followed once" do
    calls = Enum.map_join(1..30, "\n", &"defp d#{&1}, do: d#{&1 + 1}() ++ d#{&1 + 1}()")
    text = ~s|def project, do: [deps: d1()]\n#{calls}\ndefp d31, do: d1() ++ [{:a, "1"}]|
    assert {:ok, %{dependencies: [%{app: "a", scope: "runtime"}]}} = MixFile.project(text)
  end

  test "the order of the files does not matter" do
    files = %{"mix.exs" => @mix, "mix.lock" => @lock}
    one = input(files(release()), Map.merge(code(), files))
    [release, source] = one.sources
    other = %{one | sources: [%{source | items: Enum.reverse(source.items)}, release]}
    assert Analyzer.analyze(one) == Analyzer.analyze(other)
  end
end
