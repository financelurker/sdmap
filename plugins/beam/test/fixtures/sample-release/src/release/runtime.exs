# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
import Config

defmodule Env do
  def fetch!(name, defaults \\ []) do
    case config_env() do
      :prod -> System.fetch_env!(name)
      env -> System.get_env(name, defaults[env])
    end
  end
end

config :greeter, Greeter.Store,
  dir: System.get_env("GREETER_HOME", "/var/greeter"),
  api_token: Env.fetch!("GREETER_API_TOKEN", dev: "dev-token")

port = System.get_env("GREETER_PORT", "4000")

if System.get_env("GREETER_HTTP") == "true" do
  config :greeter, :http, port: String.to_integer(port), host: "localhost"
end

if config_env() == :test do
  config :greeter, :test_only, true
end

config :counter, :start_value, System.get_env("COUNTER_START", "0") |> String.to_integer()
