# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamIo.RuntimeConfigTest do
  use ExUnit.Case, async: true

  alias SdmapBeamIo.RuntimeConfig

  doctest RuntimeConfig

  # Each key with its variables as NAME (binds), NAME! (binds, required)
  # or NAME? (only read by a condition).
  defp keys(text, env \\ "prod") do
    {:ok, keys} = RuntimeConfig.read(text, env)

    for k <- keys do
      {Enum.join(k.path, "."),
       for e <- k.envs do
         e.name <> if(e.required, do: "!", else: "") <> if(e.binds, do: "", else: "?")
       end}
    end
  end

  test "config/2 and config/3 set keys, a keyword list one level deep" do
    assert keys("""
           import Config
           config :app, port: 4000, http: [ip: {0, 0, 0, 0}]
           config :app, MyApp.Repo, username: "u", ssl: [verify: :verify_peer]
           config :app, :cache, "/tmp"
           config :other, MyApp.Endpoint, server: true
           """) == [
             {"app.MyApp.Repo.ssl", []},
             {"app.MyApp.Repo.username", []},
             {"app.cache", []},
             {"app.http.ip", []},
             {"app.port", []},
             {"other.MyApp.Endpoint.server", []}
           ]
  end

  test "a value binds the variables it reads; fetch_env! makes them required" do
    assert keys("""
           config :app,
             host: System.get_env("HOST", "localhost"),
             port: System.fetch_env!("PORT") |> String.to_integer(),
             user: System.fetch_env("USER"),
             url: "http://" <> (System.get_env("HOST") || "x")
           """) == [
             {"app.host", ["HOST"]},
             {"app.port", ["PORT!"]},
             {"app.url", ["HOST"]},
             {"app.user", ["USER"]}
           ]
  end

  test "variables, the head of a pipe and the functions the file defines are followed" do
    assert keys("""
           defmodule Util do
             def fetch!(name, defaults \\\\ []) do
               case config_env() do
                 :prod -> System.fetch_env!(name)
                 env -> System.get_env(name, defaults[env])
               end
             end

             def get(name), do: Util.fetch!(name)
             def port, do: System.get_env("PORT")
           end

           user = Util.fetch!("DB_USER", dev: "postgres")
           opts = [password: System.get_env("DB_PASS")] |> Enum.reject(&is_nil/1)
           config :app, MyApp.Repo, username: user, hostname: Util.get("DB_HOST")
           config :app, MyApp.Repo, opts
           config :app, MyApp.Endpoint, http: [port: Util.port()]
           """) == [
             {"app.MyApp.Endpoint.http", ["PORT"]},
             {"app.MyApp.Repo.hostname", ["DB_HOST!"]},
             {"app.MyApp.Repo.password", ["DB_PASS"]},
             {"app.MyApp.Repo.username", ["DB_USER!"]}
           ]
  end

  test "branches on config_env() follow the release's environment; others all count" do
    text = """
    if config_env() == :prod do
      config :app, prod_only: true
    else
      config :app, other: true
    end

    unless config_env() in [:dev, :test], do: config(:app, not_dev: true)

    case config_env() do
      :test -> config :app, test_only: true
      env -> config :app, any: env
    end

    if System.get_env("SSL") == "true" do
      config :app, ssl: true
    end

    case System.get_env("SOCKET") do
      nil -> config :app, host: System.get_env("HOST")
      socket -> config :app, socket: socket
    end

    cond do
      System.get_env("A") -> config :app, a: true
      true -> :ok
    end
    """

    assert keys(text) == [
             {"app.a", ["A?"]},
             {"app.any", []},
             {"app.host", ["HOST", "SOCKET?"]},
             {"app.not_dev", []},
             {"app.prod_only", []},
             {"app.socket", ["SOCKET"]},
             {"app.ssl", ["SSL?"]}
           ]

    # Without a known environment, every branch counts.
    assert keys(text, nil) |> Enum.map(&elem(&1, 0)) == [
             "app.a",
             "app.any",
             "app.host",
             "app.not_dev",
             "app.other",
             "app.prod_only",
             "app.socket",
             "app.ssl",
             "app.test_only"
           ]
  end

  test "keys and variables are merged and sorted" do
    assert keys("""
           config :app, MyApp.Repo, port: System.get_env("PORT_A")
           config :app, MyApp.Repo, port: System.fetch_env!("PORT_B")
           """) == [{"app.MyApp.Repo.port", ["PORT_A", "PORT_B!"]}]
  end

  test "nothing is run and no atom is created" do
    name = "sdmap_runtime_config_#{System.unique_integer([:positive])}"
    module = Macro.camelize(name)

    text = """
    defmodule #{module} do
      def #{name}(pid), do: send(pid, :ran)
    end

    #{name} = #{module}.#{name}(self())
    config :#{name}, #{name}: System.get_env("#{name}")
    """

    assert [{key, [_]}] = keys(text)
    assert key == "#{name}.#{name}"
    refute_received :ran
    assert_raise ArgumentError, fn -> String.to_existing_atom(name) end
    assert_raise ArgumentError, fn -> String.to_existing_atom(module) end
  end

  test "a text too large, too deep, or not Elixir is refused" do
    assert RuntimeConfig.read(String.duplicate(" ", 1024 * 1024 + 1), "prod") ==
             {:error, :too_large}

    deep = String.duplicate("[", 100) <> String.duplicate("]", 100)
    assert RuntimeConfig.read("config :app, a: #{deep}", "prod") == {:error, :too_deep}
    assert RuntimeConfig.read("config :app, (", "prod") == {:error, :syntax}
    assert RuntimeConfig.read(<<0xFF, 0xFE>>, "prod") == {:error, :syntax}
  end
end
