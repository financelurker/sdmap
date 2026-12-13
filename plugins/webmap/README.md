<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Web map output (`sdm_webmap`)

Output `webmap`: renders the map as a static web page that works offline,
opened straight from disk. No server and no network access are needed.

- **Zoom** goes from the artifact over its areas (API, configuration,
  database, templates, jobs, files, libraries, code) and packages down to
  classes and methods. Labels appear when there is room for them.
- **Layers** (such as `java` and `libraries`) can be shown and hidden.
- **Select** an element to see where it sits, its details, what it contains,
  and its links in and out; links are drawn on the map. Following a link or
  a search result flies to that element.

The layout (a squarified treemap of the containment tree) is computed during
the build with integer coordinates, so every element stays in the same place
from build to build.

## Files

| Path | Content |
|---|---|
| `index.html` | The page |
| `data.js` | The map data; a script rather than JSON, because browsers do not let pages opened from disk fetch files |
| `assets/map.js`, `assets/map.css` | The page's script and style |
| `assets/leaflet/` | [Leaflet](https://leafletjs.com) 1.9.4 with its license |

Only attributes meant for display reach the page.

## Third-party code

`priv/vendor/leaflet/` holds Leaflet 1.9.4 (BSD-2-Clause, © 2010-2023
Volodymyr Agafonkin, © 2010-2011 CloudMade), unchanged, from the npm package
`leaflet-1.9.4.tgz` (sha1 `23fae724e282fa25745aff82ca4d394748db7d8d`):
`dist/leaflet.js`, `dist/leaflet.css`, `LICENSE` and the layer control
images.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt) for this package; Leaflet keeps
its BSD-2-Clause license.
