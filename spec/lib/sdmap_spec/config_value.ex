# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.ConfigValue do
  @moduledoc """
  Rules for configuration values, as the data model's "Configuration
  values" defines them: analyzers may use a value to derive a contract's
  address or namespace, but never record it, never use the value of a
  secret key (`secret_key?/1`), and derive nothing from a URL's user info,
  query or fragment (`url/1`).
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

      iex> SdmapSpec.ConfigValue.secret_key?("spring.datasource.password")
      true
      iex> SdmapSpec.ConfigValue.secret_key?("app.apiKey")
      true
      iex> SdmapSpec.ConfigValue.secret_key?("spring.kafka.template.default-topic")
      false
      iex> SdmapSpec.ConfigValue.secret_key?("token.issuer")
      false
  """
  @spec secret_key?(String.t()) :: boolean()
  def secret_key?(key) do
    last = key |> String.split(".") |> List.last() |> String.downcase()
    Enum.any?(@secret_words, &String.contains?(last, &1))
  end

  @doc """
  The texts of the values that a call in code is given, in order, without
  the strings that may be secrets: `"…"` for each of them where another
  value is named like a secret key.

      iex> SdmapSpec.ConfigValue.hide_secrets(["user.password", ~S("open")])
      ["user.password", ~S("…")]
      iex> SdmapSpec.ConfigValue.hide_secrets(["user.name", ~S("open")])
      ["user.name", ~S("open")]
  """
  @spec hide_secrets([String.t()]) :: [String.t()]
  def hide_secrets(texts) do
    {strings, others} = Enum.split_with(texts, &String.starts_with?(&1, ["\"", "<<\"", "~c\""]))

    if strings != [] and Enum.any?(others, &names_secret?/1),
      do: Enum.map(texts, &if(&1 in strings, do: ~S("…"), else: &1)),
      else: texts
  end

  # Whether a name outside of the strings in the text is one of a secret.
  defp names_secret?(text) do
    ~r/"(?:\\.|[^"\\])*"|[\w$]+/u
    |> Regex.scan(text)
    |> Enum.any?(fn [name] -> not String.starts_with?(name, "\"") and secret_key?(name) end)
  end

  @typedoc "What may be derived from a URL: never its user info, query or fragment."
  @type url :: %{
          scheme: String.t(),
          host: String.t(),
          port: non_neg_integer() | nil,
          path: String.t()
        }

  @doc """
  The parts of an absolute URL that may be used: scheme and host (both in
  lower case), port (if given) and path (`""` if none). User info, query
  and fragment are dropped. `:error` if it is no absolute URL with a host.

      iex> SdmapSpec.ConfigValue.url("https://user:pw@Inventory.Example:8443/api/v1?token=x#top")
      {:ok, %{scheme: "https", host: "inventory.example", port: 8443, path: "/api/v1"}}
      iex> SdmapSpec.ConfigValue.url("http://inventory")
      {:ok, %{scheme: "http", host: "inventory", port: nil, path: ""}}
      iex> SdmapSpec.ConfigValue.url("/relative/path")
      :error
  """
  @spec url(String.t()) :: {:ok, url()} | :error
  def url(text) do
    case URI.new(String.trim(text)) do
      {:ok, %URI{scheme: scheme, host: host} = uri}
      when is_binary(scheme) and is_binary(host) and host != "" ->
        {:ok,
         %{
           scheme: String.downcase(scheme),
           host: String.downcase(host),
           port: explicit_port(uri, text),
           path: uri.path || ""
         }}

      _ ->
        :error
    end
  end

  # URI fills in the scheme's default port; keep only a written one.
  defp explicit_port(%URI{port: port, host: host}, text) do
    if port != nil and
         String.contains?(String.downcase(text), String.downcase(host) <> ":#{port}"),
       do: port,
       else: nil
  end
end
