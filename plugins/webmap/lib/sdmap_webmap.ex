# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap do
  @moduledoc """
  Output `webmap`: renders the map as a static web page that works offline,
  opened straight from disk.

  The page shows nested UML diagrams that can be zoomed like a geographic
  map, from the component diagram of each artifact over the package
  diagram of its code to the class diagram of each package and the
  members of each class (see `SdmapUml`). The page loads the diagram inside
  a box only when it is zoomed in far enough, and forgets diagrams that
  have long been out of sight, so large maps stay smooth. Selecting an
  element shows its details and links, and following a link flies to the
  linked element. The page also shows the Mermaid text of each diagram.

  Files written:

    * `index.html`
    * `uml/`: the diagrams, one script per diagram (see `SdmapWebmap.Uml`)
    * `assets/`: the page's scripts and style

  Data files are scripts because browsers do not let pages opened from disk
  fetch JSON files. Layouts are computed here, in the build, but for those
  of class diagrams, which the page computes from the data alone. So it shows
  every element in the same place each time. The output has no
  options.
  """

  @behaviour SdmapSdk.Output

  alias SdmapWebmap.Uml

  @priv Path.expand("../priv", __DIR__)

  @assets [
    {"assets/uml-lod.js", "app/uml-lod.js"},
    {"assets/uml-draw.js", "app/uml-draw.js"},
    {"assets/uml-structure.js", "app/uml-structure.js"},
    {"assets/uml-list.js", "app/uml-list.js"},
    {"assets/uml.js", "app/uml.js"},
    {"assets/map.css", "app/map.css"}
  ]

  # The assets are embedded at compile time, so the output works in every
  # packaging, including escripts, which have no priv directory.
  for {_target, source} <- @assets do
    @external_resource Path.join(@priv, source)
  end

  @external_resource Path.join(@priv, "app/index.html")
  @index_template File.read!(Path.join(@priv, "app/index.html"))
  @asset_contents for {target, source} <- @assets,
                      do: {target, File.read!(Path.join(@priv, source))}

  @impl true
  def type, do: "webmap"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(options) do
    case Map.keys(options) |> Enum.sort() do
      [] -> :ok
      keys -> {:error, for(k <- keys, do: {"/" <> k, "is not an option of the webmap output"})}
    end
  end

  @impl true
  def render(input, _options), do: {:ok, with_page(Uml.files(input), input)}

  @impl true
  def render_after(input, _options, state) do
    {files, state} = Uml.files_after(input, state)
    {:ok, with_page(files, input), state}
  end

  defp with_page(files, input) do
    index = String.replace(@index_template, "{{title}}", html_escape(input.name))
    [{"index.html", index} | files ++ @asset_contents]
  end

  @impl true
  def update_sources(input, _options, read), do: Uml.update_sources(input.sources, read)

  defp html_escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&#39;")
  end
end
