<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# References between maps

A map can refer to the map of an artifact it contains. The typical case is a
product built from several modules, each its own SDMap project: the product's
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
    bundled, since the library already stands for it.

  Links between bundled elements are bundled with their ends' new ids. Links
  to elements outside the matched artifact are left out.

Analyzers of the referring project MAY use bundled elements like their own,
for example to follow a controller's mapping into an interface of another
module.

## Contracts across maps

The applications of one system each have their own map, and their flows
continue in each other: an order service requests an operation that a
payment service offers, or publishes on a channel that a shipping service
listens to. Their contracts join the maps without a reference: a reader
that has several maps follows a chain from a contract that code of one map
leaves through (a realization link with role `out`) to the code of another
map that the same contract leads into (role `in`), by
[Following a chain](data-model.md#following-a-chain). Read backwards, the
same pairs say of a contract that a map offers which contracts of other
maps come to it.

### Names of the application

The code of a serving side does not always name the service it is reached
as: an application may leave its name to the deployment, or be reached
under a name of the cluster other than the one it gives itself. A map MAY
therefore carry `services`, the names under which the application is
reached, by technology, as the project configuration gives them:

```json
"services": {"http": ["payments", "payments.internal"], "grpc": ["payments"]}
```

Across maps, a contract that the map offers (the target of a realization
link with role `in`) of a technology listed there counts as offered under
each of these names too: as if its namespace were that name, besides its
own namespace if it has one. Within the map, `services` changes nothing.
Names are lower case, as hosts are compared (see [`http`](technologies/http.md)).

### Meeting across maps

A contract that code of one map leaves through and a contract that code of
another map is reached through **meet across maps**:

- **for certain**, if they have the same contract id, both with a
  namespace, or if they do once the offering map's `services` are read as
  its namespace (`basis: id` and `basis: service`);
- **possibly**, if they would be joined by a `matches` link by the rules of
  [Matching contracts](data-model.md#matching-contracts) (with the same
  `basis` as there), once `services` are read as above;
- **possibly**, if they have the same technology and the same or an
  overlapping address and one of them has namespace `null`
  (`basis: namespace`): without a name, the reader cannot tell which
  application a request reaches, and the same address exists in many
  of them.

Only contracts of the concepts `call` and `message` meet across maps. A
`data` contract that two applications share is not recognized across
maps: its namespace is the source of each map, so that equal tables of two
applications are not taken for one. A `configuration` contract ends the
chain as within a map.

A contract may meet contracts of several other maps: an operation that two
applications offer, or a channel that several listen to. A reader names
every map that the chain may continue in, and does not pick one. A message
reaches every listener; for a call, the maps are alternatives, of which the
reader names each as possible.

What meets across maps depends on which maps the reader has, so it is not
part of a map: a map does not record the maps its contracts meet. A
reader MAY keep what it found in an index of its own, which this
specification does not define. A reader MAY bound how many maps one chain
crosses, and then says where the bound cut the chain.
