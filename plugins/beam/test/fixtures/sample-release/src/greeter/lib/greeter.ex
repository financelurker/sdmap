# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Greeter do
  @moduledoc "A behaviour of greeters."
  @callback greet(String.t()) :: String.t()

  @doc "Greets with the given greeter."
  def greet_with(module, name), do: module.greet(name)
end

defmodule Greeter.Hello do
  @moduledoc "Says hello."
  @behaviour Greeter

  @impl true
  def greet(name), do: "Hello, " <> name

  @doc "Upper cases text at compile time."
  defmacro shout(text), do: quote(do: String.upcase(unquote(text)))

  defp secret, do: :secret

  @doc "Uses a private function."
  def uses_secret, do: secret()

  @doc "Greets each name, in an anonymous function."
  def greet_all(names), do: Enum.map(names, fn name -> greet(name) end)

  @doc "The name to greet when none is given, from the configuration."
  def default_name, do: Application.fetch_env!(:greeter, :default_name)

  @doc "The settings of the greeting service, from the configuration."
  def http, do: Application.get_env(:greeter, :http, [])

  @doc "Starts a counter, an Erlang module."
  def start_counter, do: :counter_server.start_link()
end

defmodule Greeter.Point do
  @moduledoc "A point."
  defstruct [:x, :y]
end

defmodule Greeter.Failure do
  @moduledoc "A failure."
  defexception [:message]
end

defprotocol Greeter.Size do
  @moduledoc "Sizes of things."
  def size(value)
end

defimpl Greeter.Size, for: List do
  def size(list), do: length(list)
end

defmodule Greeter.Banner do
  @moduledoc "The banner of the greeter, from a file of priv/ that is embedded when compiled."
  @external_resource "priv/banner.txt"
  @banner File.read!("priv/banner.txt")

  @doc "The banner."
  def text, do: @banner
end

defmodule Greeter.Store do
  @moduledoc "Keeps greetings in files, in a folder that the environment may name."

  @doc "Reads the greetings of a folder."
  def load(dir), do: File.read(Path.join(dir, "greetings.txt"))

  @doc "Reads the greetings of the default folder."
  def load_default, do: load("/var/greeter")

  @doc "Reads the greetings of the folder that the environment names."
  def load_configured, do: load(System.get_env("GREETER_HOME", "/var/greeter"))

  @doc "Writes the greeting of a name."
  def save(name, text), do: File.write!("/var/greeter/out/#{name}.txt", text)

  @doc "The names with a greeting."
  def names, do: File.ls!("/var/greeter/out")

  @doc "The token of the greeting service."
  def token, do: System.fetch_env!("GREETER_API_TOKEN")

  @doc "Reads a file that only the caller knows."
  def read(path), do: File.read(path)
end
