<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdm_grpc_spring` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- A gRPC service `component` (`framework: "grpc"`, stereotype
  `grpc_service`) for each class with methods that grpc-spring registers; it represents
  the exposing methods, so it shows above the code on the gRPC level.
- Analyzer `grpc_spring`: links the services that grpc-spring (`net.devh`)
  registers (`@GrpcService` classes and bean methods) and the stubs it
  injects (`@GrpcClient`, `@GrpcClientBean`) to `operation` contracts of
  the technology `grpc`, building on the enrichments of `grpc_java`. The
  namespaces come from `spring.application.name` and
  `grpc.client.<name>.address`, per profile.
