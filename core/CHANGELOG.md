<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_core` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- `SdmCore.Query.chain/4` follows a call marked `dispatch: true` to every
  method that overrides the called one (following `overrides` links
  backwards, transitively, by key). Each step has the new field
  `dispatch`, `true` for such a method.
- A map cache hit no longer checks the whole cached map against the
  specification, twice: the map is checked before it is cached, and the
  cache file (format 2) carries the SHA-256 of its entry, which a hit
  checks instead. On a map of 253,539 elements and 485,577 links,
  `sdm query` with a cached map took 295.5 s and now takes 21.3 s. Cache
  files of format 1 count as a miss and are replaced by the next build.
  With `--verbose`, the log has the time of each step of a cache hit.

- `sdm query entries` lists the contracts of the specification's
  interaction concepts (`operation`, `channel`, `trigger`) with the methods
  that realize them, found through the realization links; the types
  `http_endpoint`, `remote_endpoint`, `message_channel` and
  `scheduled_job` are gone.

### Added

- `SdmCore.Query.chain/4`: the chain of interactions from a method or a
  contract, depth first: calls in the order of the code, the contracts the
  code uses, and across a contract to the code that offers a contract with
  the same contract id. `data` and `configuration` contracts end a chain;
  each element is expanded once.

- The build runs an analyzer after those it names in `runs_after/0` while
  they are ready to run; it still runs if they never do.

- `SdmCore.Query`: `find`, `show`, `links` and `entries` on a filtered map,
  sorted by stable keys and cut to a limit; elements are named by id, id
  prefix, `TYPE:KEY`, key or name. `SdmCore.Build.map/3` takes
  `cache: :only`, which reads the map only from the cache and returns the
  error `no_map` otherwise.

- Map cache (`SdmCore.MapCache`): the build keeps what the analyzers found
  in the configured `cache` directory (default `sdm/cache`), keyed by a
  digest of the snapshot without retrieval times, the configuration the
  analysis depends on and the MD5 of SDM's analyzing code. A build of an
  unchanged snapshot then skips the analysis and gives the same result. An
  unusable cache file is reported as warning `invalid_cache` and the
  snapshot analyzed again; a cache that cannot be written as warning
  `cache_not_written`. `SdmCore.build/3`, `SdmCore.build_map/3`,
  `SdmCore.Build.run/3` and `SdmCore.Build.map/3` take `cache: false` to
  analyze in any case. The log (level info) names the time of each
  analyzer and of the whole analysis.
- `SdmCore.clean/1` (`SdmCore.Clean`): removes the output directories that
  carry SDM's marker, the map cache's own files and the snapshot's manifest
  and blobs; an output directory
  SDM did not create is reported as `not_removed` and kept.

- Views: outputs get the configured `views`, or the default views
  `augmented` (all abstractions, if the map has any) and `code`, with their
  layers and abstractions resolved (`SdmCore.Build.views/3`). A configured
  view whose layers no element has is reported as warning `empty_view`,
  one that names an abstraction no representing element has as warning
  `unknown_abstraction`.
- The visibility filter hides an element that represents others unless all
  of them are visible, along whole chains of representers.

- `SdmCore.build_map/2` and `SdmCore.Build.map/2`: the map of a build
  without rendering outputs; `SdmCore.Build.filter/4` is public, for
  callers that show the map at a visibility level.
- Initial project skeleton.
- Loading and validation of the project configuration, with errors that
  point into the file.
- Snapshots: content-addressed blobs, a canonical manifest with provenance,
  integrity checks on read, and pruning of unreferenced blobs.
- Acquire: runs connectors per source, honors the `frozen`, `pinned` and
  `refreshed` modes, and keeps a failing source's previous entry.
- Build: runs analyzers in dependency order with isolated failures, checks
  every contribution, assigns visibility per source, validates the map
  against the specification, and renders each output filtered to its
  `max_visibility`.
- Output directories are replaced completely on each build, but only if SDM
  created them.
- Build applies the enrichments of analyzers to elements of earlier
  analyzers. A contribution whose enrichments name an unknown element, have
  an invalid layer name, or set an attribute that the element already has
  (or that two enrichments set) is reported and left out.
- Build keeps a visibility level that an analyzer set on an element if it is
  more restrictive than the level of the element's source; a level the
  configuration does not know counts as its most restrictive level.
- Analyzers with `"enabled": false` in the configuration do not run. The map
  lists each configured analyzer with the version of its plugin and its
  status (`ran`, `failed`, `skipped` or `excluded`), and outputs get the
  list in `SdmSdk.Output.Input`.
- Analyzers start on their own: every analyzer of the plugins is a
  candidate, and one that the configuration does not list runs when it
  applies to what earlier analyzers found. The map lists every analyzer,
  with the status `not_applicable` for those that did not apply.
