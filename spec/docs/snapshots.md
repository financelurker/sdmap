<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Snapshots

SDMap works in two steps:

1. **Acquire**: connectors read the sources and write a **snapshot**, a
   self-contained directory holding everything the build needs.
2. **Build**: SDMap turns the snapshot and the configuration into the map and
   its outputs, offline. The same snapshot, configuration and SDMap version
   always give byte-identical results.

## Layout

```
snapshot/
  manifest.json
  blobs/sha256/<first two hex digits>/<remaining 62 hex digits>
```

Each item a source delivers is stored once, under the digest of its bytes.
File names come only from digests, never from names in the source.

## Manifest

`manifest.json` follows `snapshot.schema.json`:

```json
{
  "snapshot_version": "0.1.0",
  "sources": [
    {
      "id": "petclinic",
      "type": "jar",
      "mode": "pinned",
      "items": [
        {
          "key": "artifact",
          "sha256": "…",
          "size": 1234,
          "origin": "target/spring-petclinic.jar",
          "revision": "sha256:…",
          "retrieved_at": "2026-12-13T05:00:00Z"
        }
      ]
    }
  ]
}
```

Each item records its provenance: the source (`id`), its key within the
source, where it was read from (`origin`), which revision it is, and when it
was retrieved (UTC, whole seconds). Sources are sorted by `id`, items by
`key`.

The retrieval time is part of the snapshot, not of the outputs. Outputs
identify a source's snapshot by the value id of its manifest entry.

### Sources with parts

A source can have **parts**, such as the built artifacts of a project with
several modules. Each part is an entry of its own, directly usable by the
analyzers for its type: its `id` is the id of the source, `/`, and the name
of the part (`shop/shop-core`), and its `type` can differ from that of the
source. The snapshot MUST also hold the entry of the source itself, which
has the items that belong to no part, if any. The mode of the source is the
mode of all its parts, and acquire replaces or keeps them together. A
configuration names only sources, never parts, so its ids have no `/`.

## Acquisition modes

Each source has one of three modes:

| Mode | Meaning |
|---|---|
| `frozen` | The snapshot is kept with the release. Acquire leaves the source's entry as it is; rebuilds reproduce it. |
| `pinned` | Acquire reads the source at the fixed `revision` from the configuration and fails if it differs. |
| `refreshed` | Acquire reads the source as it is now. |

Projects MAY mix modes across sources.
