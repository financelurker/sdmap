# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliInjectedTest do
  # Not async: a build here prints to standard error, which `capture_io(:stderr)`
  # captures for every process at once (see SdmapCliEffectsTest).
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  # What Spring puts into fields and parameters, beans of types of the JDK and values of
  # the configuration, leads to the tables that the endpoints write, in every output.

  @app Path.expand("../../plugins/jar/test/fixtures/mvc-app/mvc-app.jar", __DIR__)

  # The tables beside the endpoints that surely write to one.
  @sure %{
    "beans/field" => "b_field",
    "beans/constructor" => "b_constructor",
    "beans/setter" => "b_setter",
    "beans/chain" => "b_constructor",
    "beans/map" => "b_map",
    "beans/primary" => "b_primary",
    "beans/generic" => "b_generic",
    "beans/component" => "b_component",
    "beans/named" => "b_named",
    "values/field" => "v_field",
    "values/setter" => "v_setter",
    "values/default" => "v_default",
    "values/joined" => "v_joined",
    "values/statement" => "v_statement",
    "values/bean" => "v_bean",
    "values/environment" => "v_environment",
    "values/properties" => "v_properties",
    "values/parameter" => "v_parameter"
  }

  @open %{
    # A profile, or a setting, decides.
    "beans/profile" => ["b_cloud", "b_site"],
    "beans/either" => ["b_off", "b_on"],
    # What a method does with its parameter is known for all its callers together.
    "beans/passed" => ["b_passed"],
    # The JAR does not tell the setting.
    "values/nowhere" => []
  }

  @tag :tmp_dir
  test "beans of library types and settings lead to what the endpoints do", %{tmp_dir: dir} do
    config = config(dir)
    run(["run", "--config", config])

    for {name, table} <- @sure do
      assert {name, writes(name, config)} == {name, [{table, :sure}]}
      drawn = run(["diagram", "sequence", "GET /#{name}", "--config", config])
      assert {name, drawn =~ table} == {name, true}
    end

    for {name, tables} <- @open do
      assert {name, writes(name, config)} == {name, for(t <- tables, do: {t, :possible})}
    end

    # The thread that takes from the queue.
    assert run(["query", "impact", "GET /beans/queue", "--config", config]) =~
             ~r/write «sql» b_queue .*asynchronous/

    # The beans that Spring puts nowhere.
    refute run(["query", "impact", "b_never", "--config", config]) =~ "BeanController"
  end

  defp writes(name, config) do
    asked = run(["query", "impact", "GET /#{name}", "--config", config])

    for [line, table] <- Regex.scan(~r/write «sql» (\w+).*/, asked), uniq: true do
      {table, if(line =~ "possible", do: :possible, else: :sure)}
    end
    |> Enum.sort()
  end

  defp config(dir) do
    File.cp!(@app, Path.join(dir, "app.jar"))
    config = Path.join(dir, "sdmap.json")
    options = %{"path" => "app.jar"}
    source = %{"id" => "app", "type" => "jar", "mode" => "refreshed", "options" => options}

    File.write!(
      config,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "App",
        "snapshot" => "snapshot",
        "sources" => [source],
        "outputs" => []
      })
    )

    config
  end

  defp run(args) do
    {code, out} =
      with_io(fn ->
        {code, _err} = with_io(:stderr, fn -> SdmapCli.run(args) end)
        code
      end)

    assert code == 0
    out
  end
end
