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
