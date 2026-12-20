# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtmlAnalyzer.Glob do
  @moduledoc """
  Glob patterns over paths with `/`: `*` matches any text within one
  segment, `**` as a whole segment any number of segments (also none), `?`
  one character other than `/`. Everything else matches itself.
  """

  @doc """
  Whether `path` matches `pattern`.

      iex> SdmapHtmlAnalyzer.Glob.match?("**/webjars/**", "static/webjars/jquery/jquery.html")
      true
      iex> SdmapHtmlAnalyzer.Glob.match?("**/webjars/**", "webjars/x.html")
      true
      iex> SdmapHtmlAnalyzer.Glob.match?("static/*.html", "static/a/b.html")
      false
  """
  @spec match?(String.t(), String.t()) :: boolean()
  def match?(pattern, path), do: Regex.match?(regex(pattern), path)

  @doc "Whether `pattern` is a valid glob: a non-empty relative path without `..` or `\\\\`."
  @spec valid?(term()) :: boolean()
  def valid?(pattern) when is_binary(pattern) do
    pattern != "" and not String.starts_with?(pattern, "/") and
      not String.contains?(pattern, "\\") and ".." not in String.split(pattern, "/")
  end

  def valid?(_), do: false

  defp regex(pattern) do
    body =
      pattern
      |> String.split("/")
      |> segments()
      |> IO.iodata_to_binary()

    Regex.compile!("\\A" <> body <> "\\z", "u")
  end

  # A `**` segment takes any number of whole segments with their slashes.
  defp segments(["**"]), do: [".*"]
  defp segments(["**" | rest]), do: ["(?:[^/]*/)*" | segments(rest)]
  defp segments([last]), do: [segment(last)]
  defp segments([s | rest]), do: [segment(s), "/" | segments(rest)]

  defp segment(s) do
    for <<c::utf8 <- s>> do
      case c do
        ?* -> "[^/]*"
        ?? -> "[^/]"
        c -> Regex.escape(<<c::utf8>>)
      end
    end
  end
end
