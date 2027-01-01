<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_lognet_grpc` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- An application and the JARs that only it bundles are analyzed as one, so that nothing
  depends on which class is in which JAR: global and named interceptors of one JAR
  reach the services of the others.
- `short_name` and `shown_in` on operations, `shown_in` on services, for
  viewers.
- Each gRPC operation that the analyzer creates for LogNet `carries`
  its request and response message, as the `grpc_java` analyzer recorded
  them.
- Interceptors that LogNet applies: an `interceptor` in the setup of gRPC
  for each class or bean method annotated `@GRpcGlobalInterceptor`
  (linked with `intercepts`, `global: true`, to every service that keeps
  `applyGlobalInterceptors`) and for each class that
  `@GRpcService(interceptors = …)` names (linked to that service), with
  the `order` of its `@Order`.
- A gRPC service `component` (`framework: "grpc"`, stereotype
  `grpc_service`) for each class with methods that LogNet registers; it represents
  the class's bean (or the class), so the gRPC level shows one box per
  service. It runs after the `spring` analyzer, if that runs,
  so that the bean exists.
- The setup of gRPC that LogNet builds: its `server` with the port of
  `grpc.port`.
- Analyzer `lognet_grpc`: links the implementing methods of
  `@GRpcService` classes, which LogNet's grpc-spring-boot-starter
  registers, to `operation` contracts of the technology `grpc` in the
  namespace of `spring.application.name`, per profile, building on the
  enrichments of `grpc_java`.

### Changed

- The beans of the interceptors are looked up instead of searched in all links
  of the map for each interceptor. The result does not change.
- A gRPC method is named without the package of its service
  (`Greeter/Chat` instead of `io.sdmap.greeter.v1.Greeter/Chat`), as its
  `short_name`. Keys, ids, links and the attribute `contract` are
  unchanged.
- Renamed the Mix application `sdm_lognet_grpc` to `sdmap_lognet_grpc` and its modules from
  `SdmLognetGrpc` to `SdmapLognetGrpc`.

- gRPC interceptors are linked from their own `interceptCall` method
  where the class declares it (else from the interceptor as before), with
  `mechanism: pipeline`, `phase: around` and `binding`, so chains follow
  the interceptor's code.
- Interceptor `intercepts` links carry `stage: transport`.

### Fixed

- Code that the analyzer fails on leaves out only the control flow of its method, with the
  error `unreadable_code`. It ended the analyzer.
- Services in a JAR that an application bundles have the application's name.
