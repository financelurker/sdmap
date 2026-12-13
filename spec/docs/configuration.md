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

The meaning of `options` is defined by each plugin.

Besides the schema, a configuration follows these rules:

- source ids, analyzer types and output paths are unique;
- every visibility level named is one of `visibility.levels`;
- output paths and the snapshot path do not contain each other.

Validation reports each error with a JSON Pointer to the offending value.
