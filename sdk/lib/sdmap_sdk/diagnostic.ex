# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Diagnostic do
  @moduledoc """
  A problem a plugin reports: an error that stops the plugin, or a warning
  about part of its input.

  Messages and locations MUST NOT contain secrets or confidential content,
  such as configuration values or source code; they name where a problem is
  and what kind it is.
  """

  @enforce_keys [:severity, :code, :message]
  defstruct [:severity, :code, :message, location: %{}]

  @typedoc """
  * `severity`: `:error` or `:warning`
  * `code`: a stable, machine-readable reason, such as `:invalid_class_file`
  * `message`: a human-readable explanation in English
  * `location`: where the problem is, for example `%{"item" => "artifact",
    "entry" => "BOOT-INF/classes/a/B.class"}`
  """
  @type t :: %__MODULE__{
          severity: :error | :warning,
          code: atom(),
          message: String.t(),
          location: %{optional(String.t()) => String.t() | integer()}
        }

  @doc "An error diagnostic."
  @spec error(atom(), String.t(), map()) :: t()
  def error(code, message, location \\ %{}),
    do: %__MODULE__{severity: :error, code: code, message: message, location: location}

  @doc "A warning diagnostic."
  @spec warning(atom(), String.t(), map()) :: t()
  def warning(code, message, location \\ %{}),
    do: %__MODULE__{severity: :warning, code: code, message: message, location: location}
end
