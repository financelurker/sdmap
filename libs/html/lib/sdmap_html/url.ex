# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Url do
  @moduledoc """
  What a URL in an HTML attribute (`href`, `action`, `src`, …) says
  about the request it sends, read without resolving anything outside
  the document; shared by the analyzers and dialects of HTML:

    * `{:local, path}`: a path from the root of the application, such as
      `/owners/find`; query and fragment are left out
    * `{:external, host, path}`: a URL of another host (`http:`, `https:`
      or `//host`), with the host in lower case and without port, user
      info, query and fragment
    * `:fragment`: a place in the same document (`#…`), no request
    * `:script`: a `javascript:` URL, code rather than a request
    * `:ignore`: a URL of another scheme, such as `mailto:` or `data:`
    * `{:relative, path}`: a path relative to the document's own URL,
      which the document does not know
    * `:empty`: no URL, or only a query; a form then sends to the
      document's own URL
  """

  @type t ::
          {:local, String.t()}
          | {:external, String.t(), String.t()}
          | {:relative, String.t()}
          | :fragment
          | :script
          | :ignore
          | :empty

  @doc """
  Classifies a URL as written in an attribute.

      iex> SdmapHtml.Url.classify(" /owners/find?lastName=x#top ")
      {:local, "/owners/find"}
      iex> SdmapHtml.Url.classify("https://user:pw@Example.com:8443/a?b")
      {:external, "example.com", "/a"}
      iex> SdmapHtml.Url.classify("JavaScript:void(0)")
      :script
      iex> SdmapHtml.Url.classify("new")
      {:relative, "new"}
  """
  @spec classify(String.t() | nil) :: t()
  def classify(nil), do: :empty

  def classify(url) do
    url = strip(url)
    lower = String.downcase(url)

    case Regex.run(~r{\A(?:https?:)?//(.*)\z}is, url) do
      [_, rest] -> external(rest)
      nil -> other(url, lower)
    end
  end

  defp other(url, lower) do
    cond do
      url == "" -> :empty
      String.starts_with?(url, "#") -> :fragment
      String.starts_with?(lower, "javascript:") -> :script
      Regex.match?(~r/\A[a-z][a-z0-9+.-]*:/i, url) -> :ignore
      String.starts_with?(url, "/") -> {:local, path(url)}
      true -> relative(path(url))
    end
  end

  # HTML strips ASCII whitespace around URLs.
  defp strip(url), do: String.replace(url, ~r/\A[\t\n\f\r ]+|[\t\n\f\r ]+\z/, "")

  defp relative(""), do: :empty
  defp relative(path), do: {:relative, path}

  defp external(rest) do
    {authority, path} =
      case :binary.match(rest, ["/", "?", "#"]) do
        {i, _} -> {binary_part(rest, 0, i), binary_part(rest, i, byte_size(rest) - i)}
        :nomatch -> {rest, ""}
      end

    host =
      authority
      |> String.split("@")
      |> List.last()
      |> String.replace(~r/:\d*\z/, "")
      |> String.downcase()

    {:external, host, path(path)}
  end

  # The path without query and fragment.
  defp path(url) do
    [path | _] = String.split(url, ["?", "#"], parts: 2)
    path
  end

  @doc """
  A URL as it may be recorded: without user info, query and fragment.

      iex> SdmapHtml.Url.clean("https://u:secret@cdn.example.com/lib.js?token=x#a")
      "https://cdn.example.com/lib.js"
      iex> SdmapHtml.Url.clean("/js/app.js?v=3")
      "/js/app.js"
  """
  @spec clean(String.t()) :: String.t()
  def clean(url) do
    url = strip(url)
    [url | _] = String.split(url, ["?", "#"], parts: 2)

    case Regex.run(~r{\A((?:[a-z][a-z0-9+.-]*:)?//)([^/]*)(.*)\z}is, url) do
      [_, scheme, authority, rest] ->
        scheme <> (authority |> String.split("@") |> List.last()) <> rest

      nil ->
        url
    end
  end

  @doc "Whether a URL points outside the artifact: another host, or `//host`."
  @spec external?(String.t()) :: boolean()
  def external?(url), do: match?({:external, _, _}, classify(url))
end
