<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JSON output (`sdm_json`)

Output `json`: writes the map as one JSON document, `map.json`, in the form
of the specification's [map schema](../../spec/priv/schemas/map.schema.json):
the specification version, the map's name, its sources with acquisition
mode and snapshot, and its elements and links.

```json
{"type": "json", "path": "sdm/json", "max_visibility": "internal"}
```

The document is canonical JSON: object members sorted, no insignificant
white space, elements sorted by id and links by their ends and type, so the
same map always gives the same bytes. Other tools can read it, and maps of
other projects will be able to refer to it.

As with every output, the map is filtered to the output's `max_visibility`
first. The output has no options.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
