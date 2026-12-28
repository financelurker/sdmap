# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliAspectsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  # Spring AOP: LoggingAspect times the service methods, AuditAspect audits
  # orders and a failure advice runs when a lookup throws. The queries show
  # who intercepts what and where interceptors sit in a chain.
  @fixture Path.expand("../../plugins/jar/test/fixtures/aop-app/aop-app.jar", __DIR__)
  @golden Path.expand("golden/aop-app.queries.txt", __DIR__)
  @service "unit:io.sdmap.aop.service.OrderService"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "sdmap-aspects-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.cp!(@fixture, Path.join(dir, "app.jar"))

    config = %{
      "config_version" => "0.1.0",
      "name" => "AOP app",
      "snapshot" => "sdmap/snapshot",
      "sources" => [
        %{
          "id" => "app",
          "type" => "jar",
          "mode" => "refreshed",
          "options" => %{"path" => "app.jar"}
        }
      ],
      "analyzers" => [%{"type" => "jar"}, %{"type" => "spring"}],
      "outputs" => [%{"type" => "json", "path" => "sdmap/json"}]
    }

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))
    {0, _, _} = run(["acquire", "--config", path])
    {0, _, _} = run(["build", "--config", path])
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

  defp query(args, config), do: run(["query" | args] ++ ["--config", config])

  defp mask(out) do
    Regex.replace(~r/"snapshot":"[0-9a-f]{64}"/, out, ~s|"snapshot":"(masked)"|)
  end

  @queries [
    ["aspects", @service],
    ["aspects", @service, "--format", "json"],
    ["aspects", @service, "--limit", "1"],
    ["chain", "GET /orders/{id}", "--view", "code"],
    [
      "aspects",
      "io.sdmap.aop.aspect.LoggingAspect#time(Lorg/aspectj/lang/ProceedingJoinPoint;)Ljava/lang/Object;",
      "--format",
      "json"
    ]
  ]

  test "aspects and chain answer as the golden file says, twice alike",
       %{config: config} do
    actual =
      Enum.map_join(@queries, "\n", fn args ->
        assert {0, out, err} = query(args, config)
        assert {0, ^out, ^err} = query(args, config)
        stderr = if err == "", do: "", else: "[stderr] " <> err
        "$ sdmap query " <> Enum.join(args, " ") <> "\n" <> mask(out) <> stderr
      end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "an advice lists the places it intercepts", %{config: config} do
    {0, out, ""} = query(["aspects", @service, "--format", "json"], config)
    [result] = JSON.decode!(out)["results"]
    assert result["interceptors_total"] == 3
    [advice | _] = result["interceptors"]
    key = advice["code"]["key"]

    {0, out, ""} = query(["aspects", key, "--format", "json"], config)
    [result] = JSON.decode!(out)["results"]
    assert result["places_total"] == 3

    assert Enum.map(result["places"], & &1["name"]) ==
             ["find(String)", "place(String, int)", "pay(String)"]
  end

  test "sequence diagrams frame the calls that advice intercepts", %{config: config} do
    for view <- [[], ["--view", "code"]] do
      args = ["diagram", "sequence", "GET /orders/{id}"] ++ view ++ ["--config", config]
      assert {0, out, _} = run(args)
      lines = out |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)
      assert "rect rgba(127, 127, 127, 0.12)" in lines
      assert Enum.any?(lines, &String.starts_with?(&1, "Note over p0"))
      assert Enum.any?(lines, &(&1 =~ "AuditAspect.failed after_throwing"))
      assert List.last(lines) == "end"
    end
  end

  describe "aspects at places within methods, woven by the compiler of AspectJ" do
    setup do
      dir = Path.join(System.tmp_dir!(), "sdmap-steps-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      jar = "../../libs/java_archive/test/fixtures/weaving/woven.jar"
      File.cp!(Path.expand(jar, __DIR__), Path.join(dir, "app.jar"))
      path = Path.join(dir, "sdmap.json")

      config = %{
        "config_version" => "0.1.0",
        "name" => "Woven",
        "snapshot" => "sdmap/snapshot",
        "sources" => [
          %{
            "id" => "app",
            "type" => "jar",
            "mode" => "refreshed",
            "options" => %{"path" => "app.jar"}
          }
        ],
        "analyzers" => [%{"type" => "jar"}],
        "outputs" => [%{"type" => "json", "path" => "sdmap/json"}]
      }

      File.write!(path, JSON.encode!(config))
      {0, _, _} = run(["acquire", "--config", path])
      {0, _, _} = run(["build", "--config", path])
      %{steps: path}
    end

    test "the queries name the step and follow the advice there", %{steps: config} do
      assert {0, out, _} = query(["aspects", "shop.Places#fields()I"], config)
      assert [written, read] = String.split(out, "\n", trim: true)
      assert written =~ "Limits#written()V" and String.ends_with?(written, "  at line 26")
      assert read =~ "Limits#read()V" and String.ends_with?(read, "  at line 28")

      # One advice, round the method and at two of its steps.
      assert {0, out, _} = query(["aspects", "shop.Places#nested()V"], config)
      everywhere = for line <- String.split(out, "\n"), line =~ "everywhere()V", do: line
      assert [method, call, field] = everywhere
      refute method =~ "at line"
      assert call =~ "(invocation, after)" and String.ends_with?(call, "  at line 85")
      assert field =~ "(invocation, before)" and String.ends_with?(field, "  at line 87")

      assert {0, out, _} = query(["chain", "shop.Places#several()V", "--view", "code"], config)

      names =
        for line <- String.split(out, "\n", trim: true),
            do: line |> String.split(~r/ {2,}/) |> Enum.at(3)

      assert names ==
               ["save(String)", "round(ProceedingJoinPoint)", "ended()", "failed()", "behind()"]
    end

    test "a sequence diagram has a frame at the step", %{steps: config} do
      args = [
        "diagram",
        "sequence",
        "shop.Places#fields()I",
        "--view",
        "code",
        "--config",
        config
      ]

      assert {0, out, _} = run(args)

      assert [_, written, read] = String.split(out, "rect rgba")
      assert written =~ "Limits.written before" and written =~ "p1->>p2: written"
      assert read =~ "Limits.read before" and read =~ "p1->>p2: read"
      assert written =~ ~r/end\n  p1->>p3: save/
    end
  end
end
