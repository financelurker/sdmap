<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_grpc_spring` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- An application and the JARs that only it bundles are analyzed as one, so that nothing
  depends on which class is in which JAR: interceptors, services and clients of one JAR
  reach those of the others.
- `short_name` and `shown_in` on operations, `shown_in` on services, for
  viewers.
- `lines` on `requests` links: the source lines of the stub calls that
  `grpc_java` recorded.
- The `requests` links of `@GrpcClient` fields name the channel they go
  through (`clients`, the setup component `grpc_spring channel <name>`),
  so that the channel's client interceptors run on its calls; a link that
  stands for several channels is heuristic.
- Each gRPC operation that the analyzer creates for grpc-spring `carries`
  its request and response message, as the `grpc_java` analyzer recorded
  them.
- Interceptors that grpc-spring applies: an `interceptor` in the setup of
  gRPC for each class or bean method annotated
  `@GrpcGlobalServerInterceptor` or `@GrpcGlobalClientInterceptor`
  (linked with `intercepts`, `global: true`, to every service or client
  channel) and for each class that `@GrpcService(interceptors = …)` or
  `@GrpcClient(interceptors = …)` names (linked to that service or
  channel), with the `order` of its `@Order`. `interceptorNames` is not
  resolved.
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

### Changed

- gRPC requests through an asynchronous or a future stub have
  `synchronous: false`.
- The beans of the interceptors are looked up instead of searched in all links
  of the map for each interceptor. The result does not change.
- Requests name the stub calls that make them (`nodes`).
- A gRPC method is named without the package of its service
  (`Greeter/Chat` instead of `io.sdmap.greeter.v1.Greeter/Chat`), as its
  `short_name`. Keys, ids, links and the attribute `contract` are
  unchanged.
- Renamed the Mix application `sdm_grpc_spring` to `sdmap_grpc_spring` and its modules from
  `SdmGrpcSpring` to `SdmapGrpcSpring`.

- gRPC interceptors are linked from their own `interceptCall` method
  where the class declares it (else from the interceptor as before), with
  `mechanism: pipeline`, `phase: around` and `binding`, so chains follow
  the interceptor's code.
- Interceptor `intercepts` links carry `stage: transport`.

### Fixed

- Code that the analyzer fails on leaves out only the control flow of its method, with the
  error `unreadable_code`. It ended the analyzer.
- Services and clients in a JAR that an application bundles have the application's name
  and the addresses that it configures. Calls of such clients were missing.
