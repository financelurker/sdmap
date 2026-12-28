<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Configuration

A project's configuration is a JSON file that follows `config.schema.json`.
Paths are relative to the **project folder**, use `/`, and must not start
with `/` or contain `..` segments. The project folder is the directory of the
configuration file, unless an implementation keeps the configuration
elsewhere, such as in a folder of the user's settings, and names the project
folder itself.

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
| `snapshot` | The snapshot directory. Required, unless the implementation keeps the configuration outside the project folder and has a place of its own for the project's snapshot. |
| `cache` | Optional: the directory of the map cache, default `sdmap/cache`. Implementations MAY keep what the analysis of a snapshot found there and reuse it while the snapshot, the configuration and the implementation are the same; the result MUST be the same as without it. The cache holds what the snapshot holds and needs the same care. |
| `sources` | What to acquire. `type` selects the connector, `options` are passed to it. `revision` is required in mode `pinned`. |
| `analyzers` | Optional. Analyzers start on their own when they apply to the input; an entry here makes an analyzer run in any case and passes it `options`. `"enabled": false` excludes an analyzer; the map then records it as `excluded`. |
| `inferencers` | Optional. Inferencers estimate, after the analyzers, what the sources do not say for certain, such as which data structures are alike; their estimates go into the map apart from the facts (see [Inferences](data-model.md#inferences)). Only the inferencers listed here run, each with its `options`; `"enabled": false` leaves one out. Without this member, nothing is estimated. |
| `dialects` | Optional. Dialects are hooks that run inside the analyzer of their base language, such as Thymeleaf inside the `html` analyzer (see the SDK behaviour `SdmapSdk.Dialect`). Every dialect that the implementation knows runs where it applies to a document, as analyzers do; an entry here passes it `options`, and `"enabled": false` excludes it. |
| `outputs` | What to render and where. An output's `path` may be left out where the implementation has a place of its own for the project's outputs, as for `snapshot`; two outputs of one type then need a `path`. |
| `services` | Optional: the names under which the application is reached, by technology, such as `{"http": ["payments"]}`. The map carries them, so that readers of several maps continue a flow that requests one of these names in this application (see [Contracts across maps](map-references.md#contracts-across-maps)). Names are lower-case host names. |
| `views` | Optional: the [views](#views) that outputs offer |

The meaning of `options` is defined by each plugin.

Besides the schema, a configuration follows these rules:

- source ids, analyzer types, inferencer types, dialect types, the output
  paths that are given and view names are unique;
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

## User configuration

An implementation that keeps project configurations outside the project
folders lists the projects it knows in a user configuration, which follows
`user_config.schema.json`:

```json
{
  "config_version": "0.1.0",
  "engine": "podman",
  "projects": [
    {"name": "petclinic", "path": "/home/dev/src/spring-petclinic"},
    {"name": "shop", "path": "/home/dev/src/shop"}
  ]
}
```

| Member | Meaning |
|---|---|
| `engine` | Optional: how the user runs the implementation: `podman` or `docker` for its container image, `native` for a program installed on the machine. |
| `projects` | Optional. Each project's `name` (lowercase letters, digits and `-`, starting with a letter or digit) and the absolute `path` of its folder, sorted by `name`; no two projects have the same folder. |

The user configuration describes one user's machine. It is not an input of a
build: no output contains a path from it, so moving a project to another
folder changes no output.
