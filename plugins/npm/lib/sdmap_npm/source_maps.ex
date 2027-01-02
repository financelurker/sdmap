# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.SourceMaps do
  @moduledoc """
  Takes the code of an application out of the source maps of its build,
  for a folder that holds only the result of a build. A build may write
  the text of each source into the map (`sourcesContent`); without it, the
  map only names the sources.
  """

  alias SdmapJs.Json
  alias SdmapNpm.{Files, Projects}

  @doc """
  The code in a source map: the path of each source with its text, without
  the packages that were installed (`node_modules`).

      iex> SdmapNpm.SourceMaps.sources(~s({"sources": ["webpack:///./src/a.ts?1f", "b.css"], "sourcesContent": ["let a", ""]}))
      {:ok, [{"src/a.ts", "let a"}]}
      iex> SdmapNpm.SourceMaps.sources(~s({"sources": ["../../etc/a.ts"], "sourcesContent": ["let a"]}))
      {:ok, [{"etc/a.ts", "let a"}]}
      iex> SdmapNpm.SourceMaps.sources("[]")
      {:error, :invalid}
  """
  @spec sources(binary()) :: {:ok, [{String.t(), String.t()}]} | {:error, :invalid}
  def sources(content) do
    # A map may begin with a line that keeps browsers from running it.
    content = String.replace(content, ~r/\A\)\]\}'[^\n]*\n/, "")

    with {:ok, map} <- Json.object(content), do: {:ok, Enum.flat_map(parts(map), &part/1)}
  end

  # A map may be made of maps, one for each part of the built file.
  defp parts(%{"sections" => sections}) when is_list(sections),
    do: for(%{"map" => %{} = map} <- sections, do: map)

  defp parts(map), do: [map]

  defp part(%{"sources" => sources, "sourcesContent" => texts} = map)
       when is_list(sources) and is_list(texts) do
    folder = if is_binary(map["sourceRoot"]), do: map["sourceRoot"], else: ""

    for {source, text} <- Enum.zip(sources, texts),
        is_binary(source) and is_binary(text),
        # What a build makes up itself, such as `angular:script/global:scripts.js`.
        not (source =~ ~r/\A[a-z-]+:(?!\/\/)/),
        path = path(folder, source),
        "node_modules" not in Path.split(path) and Files.code?(path),
        do: {path, text}
  end

  defp part(_), do: []

  # Builds name sources by an address of their own, such as
  # `webpack:///./src/main.ts?1f2e`.
  defp path(folder, source) do
    [folder, source]
    |> Enum.map_join(
      "/",
      &(&1
        |> String.replace(~r/\A[a-z-]+:\/\/[^\/]*\//, "")
        |> String.replace(~r/\?[^\/]*\z/, ""))
    )
    |> Projects.clean()
  end
end
