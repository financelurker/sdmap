# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliCallbacksTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  # JPA callbacks: Order has callback methods of its own and of its mapped
  # super class Stamped, a listener, Spring Data auditing and Envers. The
  # queries show what runs at the events in the life of an Order, and that
  # saving or removing one runs them while a bulk update does not; the
  # sequence diagrams frame the save with them. A change without a save is
  # shown where it is made, with when it is written.
  @fixture Path.expand("../../plugins/jar/test/fixtures/callbacks-app/callbacks-app.jar", __DIR__)
  @golden Path.expand("golden/callbacks-app.queries.txt", __DIR__)

  setup_all do
    dir = Path.join(System.tmp_dir!(), "sdmap-callbacks-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.cp!(@fixture, Path.join(dir, "app.jar"))

    config = %{
      "config_version" => "0.1.0",
      "name" => "Callbacks app",
      "snapshot" => "sdmap/snapshot",
      "sources" => [
        %{
          "id" => "app",
          "type" => "jar",
          "mode" => "refreshed",
          "options" => %{"path" => "app.jar"}
        }
      ],
      "analyzers" => [%{"type" => "jar"}, %{"type" => "jpa"}, %{"type" => "spring"}],
      "outputs" => [%{"type" => "json", "path" => "sdmap/json"}]
    }

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))
    {0, _, _} = run(["acquire", "--config", path])
    {0, _, _} = run(["build", "--config", path])
    on_exit(fn -> File.rm_rf!(dir) end)
    %{config: path}
  end

  test "a diagram repeats only what the build reports of the code that it shows", %{config: path} do
    year = "io.sdmap.cb.OpenStatements#year(I)V"
    {0, text, err} = run(["diagram", "sequence", year, "--config", path])
    assert ["warning: " <> warning] = String.split(err, "\n", trim: true)
    assert warning =~ "#{year} (line 42)" and text =~ "1 note of the analysis"

    structure = ["diagram", "structure", "io.sdmap.cb.Order", "--config", path]
    assert {0, "classDiagram" <> _, ""} = run(structure)
    assert {2, "", "error: no " <> _} = run(["diagram", "sequence", "nothing", "--config", path])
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

  @commands [
    ["query", "aspects", "unit:io.sdmap.cb.Order"],
    ["query", "aspects", "io.sdmap.cb.Stamped#touch()V"],
    ["query", "chain", "io.sdmap.cb.OrderService#place()Lio/sdmap/cb/Order;"],
    ["query", "chain", "io.sdmap.cb.OrderService#place()Lio/sdmap/cb/Order;", "--view", "code"],
    ["query", "chain", "io.sdmap.cb.OrderService#closeAll()I"],
    ["query", "impact", "io.sdmap.cb.OrderService#place()Lio/sdmap/cb/Order;"],
    ["query", "impact", "io.sdmap.cb.OrderService#cancel(J)V"],
    ["diagram", "sequence", "io.sdmap.cb.OrderService#place()Lio/sdmap/cb/Order;"],
    [
      "diagram",
      "sequence",
      "io.sdmap.cb.OrderService#place()Lio/sdmap/cb/Order;",
      "--view",
      "code"
    ],
    ["diagram", "sequence", "io.sdmap.cb.OrderService#closeAll()I", "--view", "code"],
    ["diagram", "sequence", "io.sdmap.cb.OrderService#late()Ljava/util/List;", "--view", "code"],
    ["diagram", "sequence", "io.sdmap.cb.OrderService#total()J", "--view", "code"],
    ["query", "chain", "io.sdmap.cb.ChangeService#branch(JZ)V"],
    ["query", "chain", "io.sdmap.cb.ChangeService#branch(JZ)V", "--view", "code"],
    ["query", "impact", "io.sdmap.cb.ChangeService#detached(JZ)V"],
    ["query", "impact", "io.sdmap.cb.ChangeService#setter(J)V", "--format", "json"],
    ["diagram", "sequence", "io.sdmap.cb.ChangeService#setter(J)V"],
    ["diagram", "sequence", "io.sdmap.cb.ChangeService#persisted()V"],
    # What is saved in a transaction that only reads may not be stored.
    ["query", "impact", "io.sdmap.cb.ReadingService#save(Lio/sdmap/cb/Order;)V"],
    ["query", "chain", "io.sdmap.cb.ReadingService#save(Lio/sdmap/cb/Order;)V"],
    [
      "query",
      "chain",
      "io.sdmap.cb.ReadingService#inner(Lio/sdmap/cb/Order;)V",
      "--view",
      "code"
    ],
    ["query", "impact", "io.sdmap.cb.ReadingService#alone(Lio/sdmap/cb/Order;)V"],
    ["diagram", "sequence", "io.sdmap.cb.ReadingService#persist(Lio/sdmap/cb/Order;)V"],
    # The table and a file in one method: no transaction holds the file back.
    ["query", "impact", "io.sdmap.cb.ReadingService#export(Lio/sdmap/cb/Order;)V"],
    ["query", "chain", "io.sdmap.cb.ReadingService#export(Lio/sdmap/cb/Order;)V"],
    ["diagram", "sequence", "io.sdmap.cb.ReadingService#export(Lio/sdmap/cb/Order;)V"],
    # One of two queries, executed behind the branch that creates them.
    ["query", "chain", "io.sdmap.cb.Queries#oneOfTwo()V"],
    ["query", "impact", "io.sdmap.cb.Queries#oneOfTwo()V"],
    ["diagram", "sequence", "io.sdmap.cb.Queries#oneOfTwo()V"],
    ["diagram", "sequence", "io.sdmap.cb.Queries#oneOfTwo()V", "--view", "code"]
  ]

  test "aspects, chain, impact and sequence diagrams show the callbacks of an entity, twice alike",
       %{config: config} do
    actual =
      Enum.map_join(@commands, "\n", fn args ->
        assert {0, out, err} = run(args ++ ["--config", config])
        assert {0, ^out, ^err} = run(args ++ ["--config", config])
        stderr = if err == "", do: "", else: "[stderr] " <> err
        "$ sdmap " <> Enum.join(args, " ") <> "\n" <> out <> stderr
      end)
      # The snapshot names the time at which it was taken.
      |> String.replace(~r/(?<="snapshot":")[0-9a-f]+/, "…")

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end
end
