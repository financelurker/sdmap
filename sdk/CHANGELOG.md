<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: Apache-2.0
-->

# Changelog

All notable changes to `sdm_sdk` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmSdk.Aspect.Index`: where cross-cutting behaviour runs, forward (the
  methods or contract an `intercepts` link stands for, `places/2`) and
  backward (the links that apply to a method or contract,
  `interceptors/2`), with the link attribute `scope`; and the option
  `scope` of `SdmSdk.Aspect.intercepts/3`.

- `SdmSdk.Aspect`: the components of interceptors that frameworks provide
  (`framework_interceptors/3`, below the component `aspects` of an
  artifact) and `intercepts` links with the attributes of cross-cutting
  behaviour (`intercepts/3`).

### Changed

- `SdmSdk.Inference` documents the kind `match` (two elements).

### Removed

- `SdmSdk.Element` has no `visibility` and `SdmSdk.Output.Input` no
  `visibility_levels`: SDM has no visibility levels any more, and an
  output gets every element.

### Added

- `SdmSdk.Output.Input` has `inferencers`: the map's inferencers with
  version and status, or `nil` if the configuration lists none, so that an
  output can tell a map without estimates from one where none were found.

- `SdmSdk.Inferencer`, the behaviour of plugins that estimate, after the
  analyzers, what the sources do not say for certain, and
  `SdmSdk.Inference`, an estimate with its kind, elements, value (0 to
  100), method and model. `SdmSdk.Output.Input` gets the map's
  `inferences`.
- `SdmSdk.Grpc.data_type_key/1` and `carries/4`: the key of a message's
  `data_type` and the `carries` links of a new operation to its request
  and response messages.
- `SdmSdk.Grpc.interceptor/5` and `interceptor_key/2`: an interceptor as a
  setup thing (kind `interceptor`, `side`), and `intercepts/5`: its
  `intercepts` link to a service or channel, with `global`, `order` and
  `heuristic`. `channel_key/2` gives a channel's key, and
  `representative/3` the bean of a class (or the class).
- `SdmSdk.Grpc`: the gRPC service components that the specification
  defines (`services/4`, `service_key/1`), so that every analyzer that
  links gRPC services builds them the same way. A service component
  represents the bean of its class (the component that represents the
  class), else the class.
- `SdmSdk.Setup`: the setup of an artifact and of a technology and the
  things it builds (`things/5`, `key/1`), with fixed keys, so that every
  analyzer arrives at the same ids. `SdmSdk.Grpc.setup/4`, `server/4`,
  `channel/5` and `channel_members/2` build gRPC's servers and channels
  with it; targets lose user info, query and fragment.
- Optional analyzer callback `runs_after/0`: analyzers that should run
  before this one if they run at all, without being required.

- Initial project skeleton.
- Plugin behaviours 0.1.0 (draft): `SdmSdk.Connector`, `SdmSdk.Analyzer` and
  `SdmSdk.Output`, with the data structs `SdmSdk.Element`, `SdmSdk.Link`,
  `SdmSdk.Source`, `SdmSdk.Item` and `SdmSdk.Diagnostic`.
- `SdmSdk.compatible?/2` checks whether a plugin's SDK version fits.
- Items of `SdmSdk.Analyzer.SnapshotSource` also carry `origin` and
  `revision`.
- Analyzers can add layers and new attributes to elements of earlier
  analyzers: `SdmSdk.Enrichment` and the field `enrichments` of
  `SdmSdk.Analyzer.Contribution` (empty by default, so existing analyzers
  are unaffected).
- Analyzers may set the `visibility` of an element they create, for example
  one taken over from a referenced map; SDM keeps the more restrictive of it
  and the source's level.
- `SdmSdk.Output.Input` carries the map's `analyzers` with their version and
  status (empty by default, so existing outputs are unaffected).
- Optional analyzer callback `applies?/1`: an analyzer that the
  configuration does not list runs when it returns `true`.
- `SdmSdk.Output.Input` carries `views`: the views an output may offer,
  with their layers and abstractions resolved (empty by default, so
  existing outputs are unaffected).
