<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# References between maps

A map can refer to the map of an artifact it contains. The typical case is a
product built from several modules, each its own SDM project: the product's
JAR bundles the module JARs (as `library` elements), and each module has its
own map. Other cases follow the same rules: an open source library with a
published map, or a vendor that gives its customers the map of its product.

## The referenced map

A referenced map is a map document as defined in the [data model](data-model.md),
in the canonical JSON encoding, for example the file `map.json` that the
`json` output writes. It is identified by:

| Member | From |
|---|---|
| `name` | the referenced map's `name` |
| `spec_version` | the referenced map's `spec_version` |
| `purl` | the `purl` attribute of the referenced map's `artifact` element |
| `sha256` | the `sha256` attribute of the same `artifact` element |

A referenced map is untrusted input. A tool MUST validate it against
`map.schema.json` before using it, and MUST treat a map that is invalid, too
large or unreadable as a reported error of the source that delivered it, not
of the whole build.

## Matching a library

A referenced map belongs to a `library` element of the referring map if the
library's `purl` equals the `purl` of one `artifact` element of the
referenced map **and** the library's `sha256` equals that artifact's
`sha256`. Equal coordinates with a different digest (for example a rebuilt
snapshot version) do not match. A referenced map that matches no library is
reported as a warning naming the coordinates and digests on both sides, and
is not used.

## The reference

A matched `library` element gets the attribute `map`:

| Member | Meaning |
|---|---|
| `name`, `spec_version`, `purl`, `sha256` | The referenced map's identification, as above |
| `include` | `reference` or `bundle`, see below |
| `path` | The location of the referenced map exactly as the configuration names it, if it names a path (relative to the configuration file) |
| `url` | The location exactly as the configuration names it, if it names a URL |

Exactly one of `path` and `url` is present. Nothing else about the place the
map was read from (absolute paths, host names of the build machine) is
recorded.

## Reference or bundle

How much of a referenced map the referring map takes is set per source in the
configuration, with the option `include` of the connector that delivers the
map:

- `reference` (the default): only the `map` attribute. A reader that wants
  the module's elements follows `path` or `url`.
- `bundle`: the referring map also contains the referenced map's elements
  below the matched `artifact` element, so that it is complete on its own
  and works offline. Bundled elements:
  - keep their `type`, `key`, `name`, `layers` and `attributes`;
  - get the id of the referring map's source that delivered the referenced
    map as their `source`, and so a new id; the attribute `origin`
    (`{"map": <name>, "id": <id in the referenced map>}`) records where they
    come from;
  - are children of the `library` element where they were children of the
    matched `artifact` element; the `artifact` element itself is not
    bundled, since the library already stands for it;
  - get the more restrictive of their visibility in the referenced map and
    the visibility of the delivering source. A level the referring
    configuration does not know is its most restrictive level.

  Links between bundled elements are bundled with their ends' new ids. Links
  to elements outside the matched artifact are left out.

Analyzers of the referring project MAY use bundled elements like their own,
for example to follow a controller's mapping into an interface of another
module.
