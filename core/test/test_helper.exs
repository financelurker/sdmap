# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start(capture_log: true)

defmodule SdmapCore.TestHelper do
  @moduledoc false

  @plugins [
    SdmapCore.Test.Connector,
    SdmapCore.Test.Analyzer,
    SdmapCore.Test.Dependent,
    SdmapCore.Test.Crashing,
    SdmapCore.Test.Enricher,
    SdmapCore.Test.Auto,
    SdmapCore.Test.Afterward,
    SdmapCore.Test.Pairs,
    SdmapCore.Test.Summary,
    SdmapCore.Test.Broken,
    SdmapCore.Test.Output,
    SdmapCore.Test.Hosting,
    SdmapCore.Test.Dialect,
    SdmapCore.Test.OtherDialect
  ]

  def plugins, do: @plugins

  @doc "Writes a configuration into `dir`, with overrides, and returns its path."
  def write_config(dir, overrides \\ %{}) do
    config =
      Map.merge(
        %{
          "config_version" => "0.1.0",
          "name" => "Test",
          "snapshot" => "snapshot",
          "sources" => [
            %{
              "id" => "b",
              "type" => "fake",
              "mode" => "refreshed",
              "options" => %{"items" => %{"x.Y" => "x.Z", "x.Z" => ""}}
            },
            %{
              "id" => "a",
              "type" => "fake",
              "mode" => "refreshed",
              "options" => %{"items" => %{"p.Q" => ""}}
            }
          ],
          "analyzers" => [%{"type" => "dependent"}, %{"type" => "fake"}],
          "outputs" => [
            %{"type" => "lines", "path" => "out/one"},
            %{"type" => "lines", "path" => "out/two", "options" => %{"extra" => "extra.txt"}}
          ]
        },
        overrides
      )

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))
    path
  end

  def now, do: fn -> ~U[2026-12-13 10:00:00.123456Z] end

  @doc "All files below `dir`, as a map of relative path to content."
  def tree(dir) do
    for path <- Path.wildcard(Path.join(dir, "**/*"), match_dot: true),
        File.regular?(path),
        into: %{} do
      {Path.relative_to(path, dir), File.read!(path)}
    end
  end
end
