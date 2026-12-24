# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliOrderTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  # A shop whose methods make their effects in an order that a list sorted
  # by link type or name gets wrong: writes and reads around calls, a
  # loop, try and finally, a lambda that runs later, events with
  # listeners, and a private method between two writes.
  @fixture Path.expand("../../plugins/jar/test/fixtures/effects-app/effects-app.jar", __DIR__)
  @golden Path.expand("golden/effects-app.queries.txt", __DIR__)
  @ship "function:io.sdmap.effects.Shop#ship(Ljava/lang/String;)Ljava/lang/String;"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "sdmap-order-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.cp!(@fixture, Path.join(dir, "app.jar"))

    config = %{
      "config_version" => "0.1.0",
      "name" => "Effects",
      "snapshot" => "sdmap/snapshot",
      "sources" => [
        %{
          "id" => "app",
          "type" => "jar",
          "mode" => "refreshed",
          "options" => %{"path" => "app.jar"}
        }
      ],
      "outputs" => [%{"type" => "json", "path" => "sdmap/json"}]
    }

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))
    {0, _, _} = run(["run", "--config", path])
    on_exit(fn -> File.rm_rf!(dir) end)
    %{config: path}
  end

  defp run(args) do
    parent = self()

    stderr =
      capture_io(:stderr, fn ->
        stdout = capture_io(fn -> send(parent, {:code, SdmapCli.run(args)}) end)
        send(parent, {:stdout, stdout})
      end)

    assert_received {:code, code}
    assert_received {:stdout, stdout}
    {code, stdout, stderr}
  end

  # The snapshot id depends on the time of acquire.
  defp mask(out),
    do: Regex.replace(~r/"snapshot":"[0-9a-f]{64}"/, out, ~s|"snapshot":"(masked)"|)

  @queries [
    ["impact", "POST /orders"],
    ["impact", "POST /restock"],
    ["impact", "POST /cancel"],
    ["impact", "POST /clear"],
    ["impact", "POST /ship"],
    ["impact", "POST /returns"],
    ["impact", "POST /returns", "--details"],
    ["impact", "POST /returns", "--format", "json"],
    ["impact", "POST /ship", "--format", "json"],
    ["chain", "POST /ship"],
    ["chain", @ship, "--view", "code", "--depth", "2"],
    ["path", "POST /ship", "labels"],
    ["path", "POST /clear", "drafts"]
  ]

  test "impact, chain and path list what the code does in its order, as the golden file says",
       %{config: config} do
    actual =
      Enum.map_join(@queries, "\n", fn args ->
        assert {0, out, ""} = run(["query" | args] ++ ["--config", config])
        "$ sdmap query " <> Enum.join(args, " ") <> "\n" <> mask(out)
      end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end
end
