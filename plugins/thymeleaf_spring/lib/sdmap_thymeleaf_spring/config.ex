# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleafSpring.Config do
  @moduledoc """
  What the Spring Boot configuration of an artifact says about its
  Thymeleaf templates and messages, read through the document's `read`
  function (`SdmapSdk.Dialect.Document`) in the default profile, with
  Spring Boot's defaults:

    * `spring.thymeleaf.prefix` (`classpath:/templates/`) and
      `spring.thymeleaf.suffix` (`.html`): how a view name becomes a
      template's path below the classpath root;
    * `spring.messages.basename` (`messages`): the base names of the
      message bundle, separated by commas; dots and slashes both separate
      folders.

  Values are used for the analysis only and never recorded in the map.
  """

  alias SdmapJavaArchive.Properties
  alias SdmapSdk.Dialect.Document
  alias SdmapSpringConfig.Values

  @files ~w(application.properties application.yml application.yaml
            config/application.properties config/application.yml config/application.yaml)
  @max_label 200

  @enforce_keys [:prefix, :suffix, :basenames]
  defstruct [:prefix, :suffix, :basenames]

  @typedoc """
  The template prefix below the classpath root (`nil` if the templates
  are not in the artifact, such as with a `file:` prefix), the suffix,
  and the base names of the message bundle.
  """
  @type t :: %__MODULE__{prefix: String.t() | nil, suffix: String.t(), basenames: [String.t()]}

  @doc "The configuration that `document`'s artifact gives."
  @spec load(Document.t()) :: t()
  def load(%Document{} = document) do
    values = values(document)

    %__MODULE__{
      prefix: values |> value("spring.thymeleaf.prefix", "classpath:/templates/") |> prefix(),
      suffix: value(values, "spring.thymeleaf.suffix", ".html"),
      basenames: values |> value("spring.messages.basename", "messages") |> basenames()
    }
  end

  @doc """
  The view name of a document by its key, if the key has the prefix and
  the suffix.

      iex> config = %SdmapThymeleafSpring.Config{prefix: "templates/", suffix: ".html", basenames: []}
      iex> SdmapThymeleafSpring.Config.view_name(config, "templates/owners/ownerDetails.html")
      "owners/ownerDetails"
      iex> SdmapThymeleafSpring.Config.view_name(config, "static/index.html")
      nil
  """
  @spec view_name(t(), String.t() | nil) :: String.t() | nil
  def view_name(%__MODULE__{prefix: prefix, suffix: suffix}, key)
      when is_binary(prefix) and is_binary(key) do
    if String.starts_with?(key, prefix) and String.ends_with?(key, suffix) and
         byte_size(key) > byte_size(prefix) + byte_size(suffix) do
      binary_part(key, byte_size(prefix), byte_size(key) - byte_size(prefix) - byte_size(suffix))
    end
  end

  def view_name(_config, _key), do: nil

  @doc """
  The message bundle: the texts of `<basename>.properties` (the default
  bundle, never a language variant) for each base name, the first one
  that has a key winning, with white space joined and at most
  #{@max_label} characters.
  """
  @spec messages(t(), Document.t()) :: %{String.t() => String.t()}
  def messages(%__MODULE__{basenames: basenames}, %Document{} = document) do
    basenames
    |> Enum.reverse()
    |> Enum.reduce(%{}, fn base, acc ->
      case read(document, base <> ".properties") do
        {:ok, bytes} -> Map.merge(acc, texts(bytes))
        :error -> acc
      end
    end)
  end

  defp texts(bytes) do
    for {key, text} <- Properties.entries(bytes),
        label = text |> String.split() |> Enum.join(" "),
        label != "",
        into: %{},
        do: {key, String.slice(label, 0, @max_label)}
  end

  defp values(document) do
    @files
    |> Enum.flat_map(fn path ->
      case read(document, path) do
        {:ok, bytes} -> [%{path: path, entry: root(document) <> path, content: bytes}]
        :error -> []
      end
    end)
    |> Values.read()
  end

  defp value(values, key, default) do
    case Values.lookup_value(values, "default", key) do
      {:ok, value} -> String.trim(value)
      :error -> default
    end
  end

  # `classpath:/templates/` is `templates/` below the classpath root; a
  # prefix outside the artifact (`file:`, a URL) has no templates here.
  defp prefix("classpath:" <> rest), do: prefix(rest)
  defp prefix("classpath*:" <> rest), do: prefix(rest)

  defp prefix(path) do
    if String.contains?(path, [":", ".."]), do: nil, else: String.trim_leading(path, "/")
  end

  defp basenames(text) do
    for name <- String.split(text, ","),
        name = name |> String.trim() |> String.replace_prefix("classpath:", ""),
        name != "",
        not String.contains?(name, [":", ".."]),
        do: name |> String.trim_leading("/") |> String.replace(".", "/")
  end

  defp read(%Document{read: read} = document, path) when is_function(read, 1) do
    case read.(root(document) <> path) do
      {:ok, bytes} when is_binary(bytes) -> {:ok, bytes}
      _ -> :error
    end
  end

  defp read(_document, _path), do: :error

  # `BOOT-INF/classes/` for `BOOT-INF/classes/templates/a.html` with the
  # key `templates/a.html`.
  defp root(%Document{path: path, key: key}) when is_binary(path) and is_binary(key) do
    if String.ends_with?(path, key), do: String.replace_suffix(path, key, ""), else: ""
  end

  defp root(_document), do: ""
end
