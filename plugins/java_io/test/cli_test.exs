# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../libs/spring_config/test/support/bundling.ex", __DIR__)

defmodule SdmapJavaIo.CliTest do
  use ExUnit.Case, async: true

  import SdmapJavaIo.TestHelper

  alias SdmapJavaIo.Cli
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  @golden Path.expand("golden/cli-app.jsonl", __DIR__)

  setup_all do
    input = input(%{}, :cli)
    {:ok, c} = Cli.analyze(input)
    %{input: input, c: c, keys: Map.new(input.elements ++ c.elements, &{&1.id, &1.key})}
  end

  test "matches the golden file for the command line app", %{c: c} do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)
    actual = Enum.map_join(elements ++ links, &(CanonicalJson.encode!(&1) <> "\n"))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "applies to an app with picocli or Spring Shell", %{input: input} do
    assert Cli.applies?(input)
    refute SdmapJavaIo.Analyzer.applies?(input)
  end

  test "the commands of both programs, with their options and the methods that run them", %{
    c: c,
    keys: keys
  } do
    exposes =
      for l <- c.links,
          l.type == "exposes",
          into: %{},
          do: {keys[l.to], {short(keys[l.from]), l.attributes["heuristic"] == true}}

    commands =
      for %Element{type: "operation"} = e <- c.elements,
          do: {e.key, e.attributes["cli"]["options"], exposes[e.key]}

    assert Enum.sort(commands) == [
             {"cli dataflow dataflow launch-task", ["--taskName"],
              {"TaskCommands#launchTask", false}},
             {"cli dataflow dataflow stream create", ["--definition"],
              {"StreamCommands#create", false}},
             {"cli dataflow dataflow task list", ["--all", "--name"],
              {"TaskCommands#list", false}},
             {"cli dataflow tool build", ["--no-cache", "--output", "--verbose"],
              {"Build#doCall", true}},
             {"cli dataflow tool export", ["--target", "--verbose"], {"Export#apply", true}},
             {"cli dataflow tool remote add", ["--url"], {"RemoteAdd#run", false}},
             {"cli dataflow tool remote list", ["--all", "--no-cache"], {"Remote#list", false}}
           ]
  end

  test "the code that runs a command requires its options", %{c: c, keys: keys} do
    requires =
      for l <- c.links,
          l.type == "requires",
          short(keys[l.from]) == "Build#doCall",
          do: {keys[l.to], l.attributes}

    assert Enum.sort(requires) == [
             {"argument dataflow no-cache", %{"heuristic" => true}},
             {"argument dataflow output", %{"heuristic" => true}},
             {"argument dataflow verbose", %{"heuristic" => true}}
           ]
  end

  test "commands far below a program are named as not followed", %{input: input} do
    command = "picocli.CommandLine$Command"
    root = Enum.find(input.elements, &(&1.type == "unit" and &1.key =~ ~r/\.Remote$/))

    elements =
      Enum.map(input.elements, fn
        %{id: id} = e when id == root.id ->
          # A command that contains itself.
          values = %{"name" => "remote", "subcommands" => [%{"class" => root.key}]}

          %{
            e
            | attributes:
                Map.put(e.attributes, "annotations", [%{"type" => command, "values" => values}])
          }

        e ->
          e
      end)

    {:ok, c} = Cli.analyze(%{input | elements: elements})
    assert [%{code: :limit_exceeded, location: %{"element" => id}}] = c.diagnostics
    assert id == root.id
  end

  defp short(key), do: key |> String.split(".") |> List.last() |> String.split("(") |> hd()

  test "a program in a module belongs to the application that bundles it", %{input: input} do
    files = %{"application.properties" => "spring.application.name=shop\n"}
    {:ok, c} = input |> SdmapTest.Bundling.in_applications(%{"shop" => files}) |> Cli.analyze()

    namespaces =
      for %{type: "operation"} = e <- c.elements, do: e.attributes["contract"]["namespace"]

    assert Enum.uniq(namespaces) == ["shop"]
  end
end
