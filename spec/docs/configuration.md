<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Configuration

A project's configuration is a JSON file that follows `config.schema.json`.
Paths are relative to the directory of the configuration file, use `/`, and
must not start with `/` or contain `..` segments.

```json
{
  "config_version": "0.1.0",
  "name": "Spring PetClinic",
  "snapshot": "sdm/snapshot",
  "visibility": {
    "levels": ["public", "internal", "confidential"],
    "default": "confidential"
  },
  "sources": [
    {
      "id": "petclinic",
      "type": "jar",
      "mode": "pinned",
      "revision": "sha256:…",
      "visibility": "internal",
      "options": {"path": "target/spring-petclinic.jar"}
    }
  ],
  "analyzers": [{"type": "spring", "options": {"max_entries": 50000}}],
  "outputs": [
    {"type": "webmap", "path": "sdm/map", "max_visibility": "internal"}
  ],
  "views": [
    {"name": "code", "shadow": false},
    {"name": "spring"}
  ]
}
```

| Member | Meaning |
|---|---|
| `name` | The name of the map |
| `snapshot` | The snapshot directory |
| `visibility.levels` | Visibility levels, from least to most restrictive |
| `visibility.default` | The level of elements whose source sets none |
| `sources` | What to acquire. `type` selects the connector, `options` are passed to it. `revision` is required in mode `pinned`. `visibility` is the level of the source's elements. |
| `analyzers` | Optional. Analyzers start on their own when they apply to the input; an entry here makes an analyzer run in any case and passes it `options`. `"enabled": false` excludes an analyzer; the map then records it as `excluded`. |
| `outputs` | What to render, where, and up to which visibility level |
| `views` | Optional: the [views](#views) that outputs offer |

The meaning of `options` is defined by each plugin.

Besides the schema, a configuration follows these rules:

- source ids, analyzer types, output paths and view names are unique;
- every visibility level named is one of `visibility.levels`;
- output paths and the snapshot path do not contain each other.

Validation reports each error with a JSON Pointer to the offending value.

## Views

A view shows the map with a selection of its layers, and lets representing
elements shadow what they represent (see
[Representation and views](data-model.md#representation-and-views)). Each
view has

| Member | Meaning |
|---|---|
| `name` | The view's name |
| `layers` | The layers it selects; without it, all layers of the map |
| `shadow` | `true` (the default): representing elements are shown and shadow what they represent. `false`: representing elements (the `from` of a `represents` link) are left out, so the represented code is shown as it is |

Outputs that offer views offer them in the order of the configuration.

Without `views`, SDM uses default views, derived from the map alone:

- `code`: all layers, with `shadow: false`;
- if the map has `represents` links, for each layer of representing
  elements, in name order, a view of that name with all layers and
  `shadow: true`; for a Spring application, `spring`.

A view whose layers no element of the map has is reported as a warning
and offered empty.
