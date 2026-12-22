<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Similarity of data structures (`sdmap_similarity`)

Inferencer `similarity`: estimates which data structures of a map hold the
same data, also across technologies: Java data classes and records,
database tables, nodes and relationships of a graph database, and Protocol
Buffers messages. It runs only if the
configuration lists it:

```json
"inferencers": [{"type": "similarity"}]
```

It has no options.

## What it estimates

Its results are **estimates**, not facts. They go into the map's
`inferences` (see the specification's
[data model](../../spec/docs/data-model.md#inferences)), apart from the
elements and links, and outputs show them as estimates.

For each pair of structures whose value is at least 50 (shown as
`~ 0.50`), it writes an inference of kind `similar` with method
`schema_matching`, the model `rules 1, dictionary 1`, and the attributes

- `fields`: the field pairs, each with `first` (the field of the first
  element, by id), `second` and its `value`
- `signals`: what the value comes from, `fields` (the share of the fields
  that the pairs cover) and `name` (the overlap of the structure names)

The value says how well the fields of the two structures match. It is not
a probability.

Pairs that facts already join (`maps`, `copies` or `represents` links,
such as a JPA entity and its table) get no estimate.

It also writes **families**: groups of at least three structures that hold
the same data, such as an entity, its table, a DTO and a protobuf message.
The estimated pairs and the pairs that `maps` and `copies` links join
(value 100) join structures, the strongest first; a family stays at most
20 structures. A family needs at least one estimated join, and its value
is that of its weakest join. It is an inference of kind `family` with the
same method and model and the attribute

- `meanings`: the fields that hold one meaning, one entry per meaning with
  `name` (the most common field name) and `fields`, each with `element`
  (an id) and `field`; the meanings with the most fields first

`sdmap query family` and the web map show it as a matrix: a column per
structure, a row per meaning.

## Contracts that meet: inferencer `match`

The package also holds the inferencer `match` (`SdmapSimilarity.Match`).
It rates each `matches` link (see the specification's
[Matching contracts](../../spec/docs/data-model.md#matching-contracts)):
how likely the two contracts meet at run time, such as a folder that one
system writes and another one watches. It runs only if the configuration
lists it:

```json
"inferencers": [{"type": "match"}]
```

It has no options. For each `matches` link, it writes an inference of
kind `match` with method `pattern_rules` and the model `rules 1`. The
value comes from fixed rules:

| Signal | Points |
|---|---|
| `basis` `pattern` (the whole patterns overlap) | 60 |
| `basis` `suffix` (only their ends do) | 30 |
| each constant segment both paths have at the same place (from the start for `pattern`, from the end for `suffix`) | +10, at most +30 |
| both contracts name the same namespace (not `null`) | +10 |
| each further `matches` link of the busier contract | −5, at most −30 |

The value is kept between 0 and 100, and its attributes `basis`,
`shared_segments`, `namespace` (`equal` or `none`) and `candidates` say
what it comes from. `/exchange/invoices/{}.xml` written by one system and
`/exchange/invoices/*.xml` watched by another get 80; `/out/orders/{}.csv`
and `/in/orders/*.csv` get 40.

## How

Classical schema matching, without training and without any model file:

1. **Structures:** classes and records that look like data (instance
   fields, mostly accessors, no Spring stereotype, not generated code),
   tables with their columns, nodes and relationships of a graph database
   with their properties, and Protocol Buffers messages.
2. **Names:** split into tokens (`customerId` → `customer`, `id`), lower
   case, singular, with a small English and German synonym dictionary. A
   field drops the structure's own name as a prefix (`customer_name` in
   `customers` → `name`), and the structure name drops role words such as
   `dto`, `entity` or `request`.
3. **Fields:** each pair of fields gets a score from its name tokens
   (weighted by how rare a token is in the map, and Jaro-Winkler for
   spelling) and from its type (a Java `long`, an SQL `bigint` and a
   protobuf `int64` are all integers).
4. **Assignment:** the best one-to-one pairing of the fields (Hungarian
   method on integer scores).
5. **Value:** 80% from how many of the fields the pairs cover, 20% from
   the overlap of the structure names; at least two field pairs.

Not every pair is compared: candidates share a field or name token, and
each structure keeps at most 25 of them. The result is the same for the
same map, whatever the order of its elements.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
