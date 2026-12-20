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
  "snapshot": "sdmap/snapshot",
  "sources": [
    {
      "id": "petclinic",
      "type": "jar",
      "mode": "pinned",
      "revision": "sha256:…",
      "options": {"path": "target/spring-petclinic.jar"}
    }
  ],
  "analyzers": [{"type": "spring", "options": {"max_entries": 50000}}],
  "outputs": [
    {"type": "webmap", "path": "sdmap/map"}
  ],
  "views": [
    {"name": "augmented", "abstractions": "all"},
    {"name": "code", "abstractions": "none"}
  ]
}
```

| Member | Meaning |
|---|---|
| `name` | The name of the map |
| `snapshot` | The snapshot directory |
| `cache` | Optional: the directory of the map cache, default `sdmap/cache`. Implementations MAY keep what the analysis of a snapshot found there and reuse it while the snapshot, the configuration and the implementation are the same; the result MUST be the same as without it. The cache holds what the snapshot holds and needs the same care. |
| `sources` | What to acquire. `type` selects the connector, `options` are passed to it. `revision` is required in mode `pinned`. |
| `analyzers` | Optional. Analyzers start on their own when they apply to the input; an entry here makes an analyzer run in any case and passes it `options`. `"enabled": false` excludes an analyzer; the map then records it as `excluded`. |
| `inferencers` | Optional. Inferencers estimate, after the analyzers, what the sources do not say for certain, such as which data structures are alike; their estimates go into the map apart from the facts (see [Inferences](data-model.md#inferences)). Only the inferencers listed here run, each with its `options`; `"enabled": false` leaves one out. Without this member, nothing is estimated. |
| `dialects` | Optional. Dialects are hooks that run inside the analyzer of their base language, such as Thymeleaf inside the `html` analyzer (see the SDK behaviour `SdmapSdk.Dialect`). Every dialect that the implementation knows runs where it applies to a document, as analyzers do; an entry here passes it `options`, and `"enabled": false` excludes it. |
| `outputs` | What to render and where |
| `views` | Optional: the [views](#views) that outputs offer |

The meaning of `options` is defined by each plugin.

Besides the schema, a configuration follows these rules:

- source ids, analyzer types, inferencer types, dialect types, output
  paths and view names are unique;
- output paths, the snapshot path and the cache path do not contain each
  other.

Validation reports each error with a JSON Pointer to the offending value.

## Views

A view shows the map with a selection of its layers and of its
**abstractions**: the layers of representing elements (the `from` of a
`represents` link), such as `spring` for Spring beans. The elements of the
abstractions a view selects shadow what they represent; the elements of
other abstractions are left out (see
[Representation and views](data-model.md#representation-and-views)). Code
that no selected abstraction represents is shown as it is. Each view has

| Member | Meaning |
|---|---|
| `name` | The view's name |
| `layers` | The layers it selects; without it, all layers of the map |
| `abstractions` | `"all"` (the default): every abstraction of the map. `"none"`: no abstraction, so the code is shown as it is. A list of layer names: those abstractions |

Outputs that offer views offer them in the order of the configuration; the
first is the one they show first.

Without `views`, SDMap uses default views, derived from the map alone:

- if the map has `represents` links, `augmented`: all layers and all
  abstractions, so the highest abstraction of each element shows;
- `code`: all layers, without abstractions.

A view whose layers no element of the map has, or that names an
abstraction that no representing element of the map has, is reported as a
warning; it is offered all the same.
