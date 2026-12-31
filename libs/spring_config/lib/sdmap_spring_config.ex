# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig do
  @moduledoc """
  Spring's configuration, shared by Software Documentation Map plugins.

  This module holds Spring's conventions: which files hold configuration
  keys, how `@Value` placeholders name keys, and how
  `@ConfigurationProperties` fields map to keys. `SdmapSpringConfig.Values`
  reads the values of the configuration files per profile, and
  `SdmapSpringConfig.Yaml` reads their YAML form. Only text is parsed;
  nothing is executed.
  """

  @config_file ~r{\A(?:config/)?application(?:-([^/]+))?\.(?:properties|ya?ml)\z}

  @doc """
  If `path` (relative to the classpath root) is a configuration file that
  Spring Boot reads, returns `{:ok, profile}`, where the profile is
  `"default"` for `application.properties` and `application.yml`.
  Otherwise `:error`.

      iex> SdmapSpringConfig.config_file("application-mysql.properties")
      {:ok, "mysql"}
      iex> SdmapSpringConfig.config_file("config/application.properties")
      {:ok, "default"}
      iex> SdmapSpringConfig.config_file("application-dev.yml")
      {:ok, "dev"}
      iex> SdmapSpringConfig.config_file("application.yaml")
      {:ok, "default"}
      iex> SdmapSpringConfig.config_file("messages/messages.properties")
      :error
  """
  @spec config_file(String.t()) :: {:ok, String.t()} | :error
  def config_file(path) do
    case Regex.run(@config_file, path) do
      [_] -> {:ok, "default"}
      [_, profile] -> {:ok, profile}
      nil -> :error
    end
  end

  @doc ~S"""
  The configuration keys that a `@Value` expression names, sorted: every
  `${key}` and `${key:default}`, including placeholders nested in
  defaults. SpEL expressions (`#{...}`) are not evaluated.

      iex> SdmapSpringConfig.placeholder_keys("${a.b:${c}}-${d}")
      ["a.b", "c", "d"]
      iex> SdmapSpringConfig.placeholder_keys("#{1 + 2}")
      []
  """
  @spec placeholder_keys(String.t()) :: [String.t()]
  def placeholder_keys(expression) do
    expression |> scan([]) |> Enum.reject(&(&1 == "")) |> Enum.uniq() |> Enum.sort()
  end

  @doc ~S"""
  The expression of the setting that code asks the `Environment` for: a call of
  `getProperty` or `getRequiredProperty` by its class, name and descriptor, with the
  values of its arguments; or nil.

      iex> call = {"org.springframework.core.env.Environment", "getProperty", ""}
      iex> SdmapSpringConfig.asked(call, [[{:text, "app.table"}]])
      "${app.table}"
      iex> SdmapSpringConfig.asked(call, [[{:text, "app.table"}], [{:text, "orders"}]])
      "${app.table:orders}"
  """
  @spec asked({String.t(), String.t(), String.t()}, [[term()]]) :: String.t() | nil
  def asked({"org.springframework.core.env." <> _, name, _}, [[{:text, key}] | rest])
      when name in ["getProperty", "getRequiredProperty"] do
    case List.last(rest) do
      [{:text, default}] -> "${#{key}:#{default}}"
      _ -> "${#{key}}"
    end
  end

  def asked(_call, _arguments), do: nil

  @doc ~S"""
  A `@Value` expression, or the text of one that is only a text in SpEL.

      iex> SdmapSpringConfig.expression("\#{'orders'}")
      "orders"
      iex> SdmapSpringConfig.expression("${app.table}")
      "${app.table}"
  """
  @spec expression(String.t()) :: String.t()
  def expression(text) do
    case Regex.run(~r/\A#\{\s*'([^']*)'\s*\}\z/, text) do
      [_, constant] -> constant
      nil -> text
    end
  end

  defp scan(text, acc) do
    case next_placeholder(text) do
      {:ok, _before, key, default, after_} -> scan(after_, scan(default || "", [key | acc]))
      :none -> acc
    end
  end

  @doc ~S"""
  The first placeholder in `text`: the text before it, its key, its
  default (`nil` if it has none) and the text after it. The key ends at
  the first `:` outside nested placeholders, the placeholder at the `}`
  that closes it (or the end of the text).

      iex> SdmapSpringConfig.next_placeholder("a-${b:${c}}-d")
      {:ok, "a-", "b", "${c}", "-d"}
      iex> SdmapSpringConfig.next_placeholder("${x}")
      {:ok, "", "x", nil, ""}
      iex> SdmapSpringConfig.next_placeholder("plain")
      :none
  """
  @spec next_placeholder(String.t()) ::
          {:ok, String.t(), String.t(), String.t() | nil, String.t()} | :none
  def next_placeholder(text) do
    case :binary.split(text, "${") do
      [before, rest] ->
        {inner, after_} = take_braced(rest, 0, [])
        {key, default} = split_default(inner, 0, [])
        {:ok, before, String.trim(key), default, after_}

      [_] ->
        :none
    end
  end

  # The text up to the `}` that closes the placeholder, and what follows it.
  defp take_braced(<<>>, _depth, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), ""}

  defp take_braced(<<"}", rest::binary>>, 0, acc),
    do: {IO.iodata_to_binary(Enum.reverse(acc)), rest}

  defp take_braced(<<"}", rest::binary>>, d, acc), do: take_braced(rest, d - 1, ["}" | acc])
  defp take_braced(<<"${", rest::binary>>, d, acc), do: take_braced(rest, d + 1, ["${" | acc])
  defp take_braced(<<c, rest::binary>>, d, acc), do: take_braced(rest, d, [c | acc])

  # `key:default`, where the key ends at the first `:` outside nested
  # placeholders; no `:`, no default.
  defp split_default(<<>>, _depth, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), nil}

  defp split_default(<<":", rest::binary>>, 0, acc),
    do: {IO.iodata_to_binary(Enum.reverse(acc)), rest}

  defp split_default(<<"${", rest::binary>>, d, acc), do: split_default(rest, d + 1, ["${" | acc])

  defp split_default(<<"}", rest::binary>>, d, acc),
    do: split_default(rest, max(d - 1, 0), ["}" | acc])

  defp split_default(<<c, rest::binary>>, d, acc), do: split_default(rest, d, [c | acc])

  @doc """
  The canonical key of a `@ConfigurationProperties` field: the prefix, a
  dot, and the field name in kebab case.

      iex> SdmapSpringConfig.property_key("sample", "pageSize")
      "sample.page-size"
  """
  @spec property_key(String.t(), String.t()) :: String.t()
  def property_key(prefix, field), do: prefix <> "." <> kebab(field)

  defp kebab(name) do
    name
    |> String.replace(~r/([a-z0-9])([A-Z])/, "\\1-\\2")
    |> String.downcase()
  end
end
