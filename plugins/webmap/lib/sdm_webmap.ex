# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap do
  @moduledoc """
  Output `webmap`: renders the map as a static web page that works offline,
  opened straight from disk.

  The page has two views:

    * **UML** (the default): nested UML diagrams that can be zoomed like a
      geographic map, from the component diagram of each artifact over the
      package diagram of its code to the class diagram of each package and
      the members of each class (see `SdmUml`). The page loads the diagram
      inside a box only when it is zoomed in far enough, and forgets
      diagrams that have long been out of sight, so large maps stay smooth.
    * **Tiles**: the containment tree of the map as nested tiles, drawn with
      Leaflet, which the page loads only when this view is opened.

  In both, layers (such as `java`, `spring`, `libraries`) can be shown and
  hidden; selecting an element shows its details and links, and following a
  link flies to the linked element. The UML view also shows the Mermaid
  text of each diagram.

  Files written:

    * `index.html`
    * `uml/`: the UML view's data, one script per diagram (see
      `SdmWebmap.Uml`)
    * `data.js`: the tile view's data
    * `assets/`: the page's scripts and style, and Leaflet 1.9.4
      (BSD-2-Clause)

  Data files are scripts because browsers do not let pages opened from disk
  fetch JSON files. Layouts are computed here, in the build, so the page
  shows every element in the same place each time. The output has no
  options.
  """

  @behaviour SdmSdk.Output

  alias SdmSpec.CanonicalJson
  alias SdmWebmap.{Data, Uml}

  @priv Path.expand("../priv", __DIR__)

  @assets [
    {"assets/uml-lod.js", "app/uml-lod.js"},
    {"assets/uml-draw.js", "app/uml-draw.js"},
    {"assets/uml.js", "app/uml.js"},
    {"assets/map.js", "app/map.js"},
    {"assets/map.css", "app/map.css"},
    {"assets/leaflet/leaflet.js", "vendor/leaflet/leaflet.js"},
    {"assets/leaflet/leaflet.css", "vendor/leaflet/leaflet.css"},
    {"assets/leaflet/LICENSE", "vendor/leaflet/LICENSE"},
    {"assets/leaflet/images/layers.png", "vendor/leaflet/images/layers.png"},
    {"assets/leaflet/images/layers-2x.png", "vendor/leaflet/images/layers-2x.png"}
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
  def render(input, _options) do
    data = Data.build(input)
    script = ["window.SDM_MAP = ", CanonicalJson.encode!(data), ";\n"]
    index = String.replace(@index_template, "{{title}}", html_escape(input.name))
    uml = Uml.files(input, Data.shown_attributes())
    {:ok, [{"index.html", index}, {"data.js", script} | uml ++ @asset_contents]}
  end

  defp html_escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&#39;")
  end
end
