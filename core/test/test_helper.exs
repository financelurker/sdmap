# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start(capture_log: true)

defmodule SdmCore.TestHelper do
  @moduledoc false

  @plugins [
    SdmCore.Test.Connector,
    SdmCore.Test.Analyzer,
    SdmCore.Test.Dependent,
    SdmCore.Test.Crashing,
    SdmCore.Test.Enricher,
    SdmCore.Test.Leveled,
    SdmCore.Test.Auto,
    SdmCore.Test.Afterward,
    SdmCore.Test.Output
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
          "visibility" => %{
            "levels" => ["public", "internal", "confidential"],
            "default" => "confidential"
          },
          "sources" => [
            %{
              "id" => "b",
              "type" => "fake",
              "mode" => "refreshed",
              "visibility" => "public",
              "options" => %{"items" => %{"x.Y" => "x.Z", "x.Z" => ""}}
            },
            %{
              "id" => "a",
              "type" => "fake",
              "mode" => "refreshed",
              "visibility" => "internal",
              "options" => %{"items" => %{"p.Q" => ""}}
            }
          ],
          "analyzers" => [%{"type" => "dependent"}, %{"type" => "fake"}],
          "outputs" => [
            %{"type" => "lines", "path" => "out/public", "max_visibility" => "public"},
            %{"type" => "lines", "path" => "out/internal", "max_visibility" => "internal"}
          ]
        },
        overrides
      )

    path = Path.join(dir, "sdm.json")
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
