<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_lognet_grpc` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- A gRPC service `component` (`framework: "grpc"`, stereotype
  `grpc_service`) for each class with methods that LogNet registers; it represents
  the exposing methods, so it shows above the code on the gRPC level.
- Analyzer `lognet_grpc`: links the implementing methods of
  `@GRpcService` classes, which LogNet's grpc-spring-boot-starter
  registers, to `operation` contracts of the technology `grpc` in the
  namespace of `spring.application.name`, per profile, building on the
  enrichments of `grpc_java`.
