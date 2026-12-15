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
  the class's bean (or the class), so the gRPC level shows one box per
  service. It runs after the `spring` analyzer, if that runs,
  so that the bean exists.
- The setup of gRPC that grpc-spring builds: its `server` with the port of
  `grpc.server.port` and a `channel` for each client name, with its
  configured address as target and its namespace.
- Analyzer `grpc_spring`: links the services that grpc-spring (`net.devh`)
  registers (`@GrpcService` classes and bean methods) and the stubs it
  injects (`@GrpcClient`, `@GrpcClientBean`) to `operation` contracts of
  the technology `grpc`, building on the enrichments of `grpc_java`. The
  namespaces come from `spring.application.name` and
  `grpc.client.<name>.address`, per profile.
