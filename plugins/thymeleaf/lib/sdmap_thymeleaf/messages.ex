# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleaf.Messages do
  @moduledoc """
  The default message bundle of an artifact: the texts of
  `<basename>.properties` below the classpath root, for the first base
  name that the artifact has. Language variants (`messages_de.properties`)
  are never read: a readable name needs one fixed rule, and SDMap records no
  language variants.
  """

  alias SdmapJavaArchive.Properties
  alias SdmapSdk.Dialect.Document

  @max 200

  @doc """
  The bundle for `document`, read through its `read` function from the
  classpath root that its path and key imply, as `%{key => text}`. Empty
  if the document cannot read files or no base name is found.
  """
  @spec load(Document.t(), [String.t()]) :: %{String.t() => String.t()}
  def load(%Document{read: read} = document, basenames) when is_function(read, 1) do
    root = root(document)

    Enum.find_value(basenames, %{}, fn basename ->
      case read.(root <> basename <> ".properties") do
        {:ok, bytes} when is_binary(bytes) -> Map.new(Properties.entries(bytes))
        _ -> nil
      end
    end)
  end

  def load(_document, _basenames), do: %{}

  @doc """
  The readable text of a key: its text in the bundle, with whitespace
  joined and at most #{@max} characters, or `nil` if the bundle does not
  have it. Then another dialect may know the text (such as
  `thymeleaf_spring` from `spring.messages.basename`), or the base
  analyzer takes the text of the markup.

      iex> SdmapThymeleaf.Messages.label(%{"owner.lastName" => " Last\\n name "}, "owner.lastName")
      "Last name"
      iex> SdmapThymeleaf.Messages.label(%{}, "owner.lastName")
      nil
  """
  @spec label(%{String.t() => String.t()}, String.t()) :: String.t() | nil
  def label(bundle, key) do
    case bundle |> Map.get(key, "") |> String.split() |> Enum.join(" ") do
      "" -> nil
      text -> String.slice(text, 0, @max)
    end
  end

  @doc """
  The classpath root that a document's path and key imply, such as
  `BOOT-INF/classes/` for `BOOT-INF/classes/templates/a.html` with the key
  `templates/a.html`; `""` if they imply none.
  """
  @spec root(Document.t()) :: String.t()
  def root(%Document{path: path, key: key}) when is_binary(path) and is_binary(key) do
    if String.ends_with?(path, key), do: String.replace_suffix(path, key, ""), else: ""
  end

  def root(_document), do: ""
end
