# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.Http do
  @moduledoc """
  The operations that the code of an application requests over HTTP, from the URL
  as the code assembles it: with the settings that its placeholders name, and joined
  to the base URL of the client if it is relative.

  Only the host and the path of a URL are used, never its user info, query or
  fragment (`SdmapSpec.ConfigValue.url/1`). What the code computes is `{}`: a host
  with it is not known, and a URL without anything else names no operation.
  """

  alias SdmapSpec.{ConfigValue, Contract}
  alias SdmapSpringConfig.Values

  # URLs of these are no HTTP requests.
  @others ~r/\A\s*(file|jar|ftp|jrt|classpath|data|mailto):/i

  @typedoc "A request, with the settings that it follows from."
  @type request :: %{
          http_method: String.t(),
          namespace: String.t() | nil,
          path: String.t(),
          resolved_from: [%{String.t() => String.t()}]
        }

  @doc """
  The requests to `url`, one per distinct result over the profiles. A relative one
  is joined to the base URL in `bases`, if there is exactly one. `:unresolved`
  stands for one that names no operation, and `{text, reason}` for a text with a
  placeholder without a value, which stays as written.
  """
  @spec requests(String.t(), String.t(), [String.t()], Values.t()) ::
          [request() | :unresolved | {String.t(), term()}]
  def requests(http, url, bases, values) do
    {urls, problems} = candidates(url, values)

    bases =
      case bases do
        [text] -> text |> candidates(values) |> elem(0) |> absolute()
        _ -> []
      end

    requests =
      for {value, sources} <- urls, found <- address(value, bases) do
        with {namespace, path, base_sources} <- found do
          %{
            http_method: http,
            namespace: namespace && Contract.http_namespace(namespace),
            path: path,
            resolved_from:
              Values.resolved_from("address", sources) ++
                Values.resolved_from("namespace", base_sources)
          }
        end
      end

    Enum.uniq_by(requests, &(is_map(&1) && {&1.namespace, &1.path, &1.http_method})) ++ problems
  end

  defp candidates(text, values) do
    case Values.resolve(values, text) do
      {:ok, candidates} -> {Enum.map(candidates, &{&1.value, &1.sources}), []}
      {:error, reason} -> {[{text, []}], [{text, reason}]}
    end
  end

  defp absolute(candidates) do
    for {value, sources} <- candidates, {:ok, url} <- [ConfigValue.url(value)], do: {url, sources}
  end

  defp address(value, bases) do
    if value =~ @others do
      []
    else
      case ConfigValue.url(value) do
        {:ok, url} -> [{url.host, join(url.path, ""), []}]
        :error -> value |> strip() |> open(bases)
      end
    end
  end

  # A URL of which the code computes a part of the host or port, or what follows
  # them (`http://localhost:8080{}`).
  defp open(text, bases) do
    case Regex.run(
           ~r{\A\s*[a-z][a-z0-9+.-]*://(?:[^/@]*@)?([^/:]*)(?::(?:\d+|\{\}))?(.*)}is,
           text
         ) do
      [_, host, path] ->
        if String.replace(path, ["{}", "/"], "") == "",
          do: [:unresolved],
          else: [{known(host), join(path, ""), []}]

      nil ->
        relative(text, bases)
    end
  end

  defp known(host), do: if(not String.contains?(host, "{}"), do: host)

  defp relative(path, []), do: [{nil, join("", path), []}]

  defp relative(path, bases),
    do: for({url, sources} <- bases, do: {url.host, join(url.path, path), sources})

  defp strip(path), do: path |> String.split(["?", "#"], parts: 2) |> hd()

  @doc """
  Joins a base path and a path as Spring does.

      iex> SdmapSpringConfig.Http.join("/owners", "/{id}")
      "/owners/{id}"
      iex> SdmapSpringConfig.Http.join("owners/", "")
      "/owners/"
      iex> SdmapSpringConfig.Http.join("", "")
      "/"
  """
  @spec join(String.t(), String.t()) :: String.t()
  def join(base, path) do
    joined =
      case {base, path} do
        {b, ""} -> b
        {"", p} -> p
        {b, p} -> String.trim_trailing(b, "/") <> "/" <> String.trim_leading(p, "/")
      end

    case joined do
      "/" <> _ -> joined
      other -> "/" <> other
    end
  end
end
