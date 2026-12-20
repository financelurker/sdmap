<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JSON output (`sdmap_json`)

Output `json`: writes the map as one JSON document, `map.json`, in the form
of the specification's [map schema](../../spec/priv/schemas/map.schema.json):
the specification version, the map's name, its sources with acquisition
mode and snapshot, and its elements and links.

```json
{"type": "json", "path": "sdmap/json"}
```

The document is canonical JSON: object members sorted, no insignificant
white space, elements sorted by id and links by their ends and type, so the
same map always gives the same bytes. Other tools can read it, and maps of
other projects will be able to refer to it.

The document holds the whole map. The output has no options.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
