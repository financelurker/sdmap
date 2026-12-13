<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Map references (`sdm_map`)

Connector and analyzer `sdm_map`: connect the map of a project to the maps
of the artifacts it bundles, as the specification's
[References between maps](../../spec/docs/map-references.md) defines it.
The typical case is a product built from several modules, each its own SDM
project: the product's JAR bundles the module JARs, and each module has its
own map.

The module writes its map with the [`json`](../json/) output. The product
names that map as a source; the analyzer `sdm_map` then starts on its own:

```json
{
  "sources": [
    {"id": "app", "type": "jar", "mode": "refreshed", "options": {"path": "target/app.jar"}},
    {"id": "orders", "type": "sdm_map", "mode": "refreshed", "visibility": "internal",
     "options": {"path": "../orders/sdm/json", "include": "reference"}}
  ]
}
```

## Connector options

| Option | Meaning |
|---|---|
| `path` (required) | The map document, relative to the configuration file, or the directory that holds it as `map.json`. It may lead out of the project, but must not be absolute, because it is recorded in the map. |
| `include` | `reference` (default): the library only records the reference. `bundle`: the map also contains the module's elements, so it is complete on its own. |

In mode `pinned`, the source's `revision` is `sha256:` and the digest of the
map document. A `frozen` source keeps the map and the options it was
acquired with.

## What the analyzer does

The analyzer requires `jar`, applies when there is a source of type
`sdm_map`, and has no options. A referenced map belongs to
a `library` element if the library's purl and SHA-256 equal those of an
`artifact` element of the map; equal coordinates with another digest, for
example a rebuilt snapshot version, do not match and are reported with the
digests on both sides.

A matched library gets the attribute `map` with the referenced map's name,
specification version, purl and SHA-256, the `include` option and the
`path` as configured. With `bundle`, the elements below the module's
artifact become children of the library, with the source's id, the
attribute `origin` (the referenced map's name and the element's id there)
and the more restrictive of their level in the referenced map and the
source's `visibility`.

A referenced map is untrusted input: it is validated against the map schema
and only read. A map that is missing, too large (over 256 MiB), invalid or
matches no library is reported as a warning, and the build goes on.

Locations by URL are planned; the option `url` is refused until then.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
