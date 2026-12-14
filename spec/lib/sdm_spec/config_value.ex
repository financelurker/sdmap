# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSpec.ConfigValue do
  @moduledoc """
  Rules for configuration values, as the data model's "Configuration
  values" defines them: analyzers may use a value to derive a contract's
  address or namespace, but never record it, and never use the value of a
  secret key.
  """

  @secret_words ~w(password passwd secret token key credentials private)

  @doc """
  The words that make a key a secret key if its last segment contains
  one of them, ignoring case.
  """
  @spec secret_words() :: [String.t()]
  def secret_words, do: @secret_words

  @doc """
  Whether `key` is a secret key: its last segment (after the last `.`)
  contains one of `secret_words/0`, ignoring case. The value of a secret
  key is never used.

      iex> SdmSpec.ConfigValue.secret_key?("spring.datasource.password")
      true
      iex> SdmSpec.ConfigValue.secret_key?("app.apiKey")
      true
      iex> SdmSpec.ConfigValue.secret_key?("spring.kafka.template.default-topic")
      false
      iex> SdmSpec.ConfigValue.secret_key?("token.issuer")
      false
  """
  @spec secret_key?(String.t()) :: boolean()
  def secret_key?(key) do
    last = key |> String.split(".") |> List.last() |> String.downcase()
    Enum.any?(@secret_words, &String.contains?(last, &1))
  end
end
