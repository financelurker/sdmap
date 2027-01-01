<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_grpc_java` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- An application and the JARs that only it bundles are analyzed as one, so that nothing
  depends on which class is in which JAR: a service of one JAR that the server in
  another registers, constant addresses, interceptors and messages.
- The target of a channel that a caller in another JAR of the map gives is found.
- Requests through an asynchronous or a future stub have `synchronous: false`.
- The `builder` of a message, beside its `class`.
- `short_name` and `shown_in` on operations, `shown_in` on messages and
  services, for viewers.
- A field of a message whose type is a message or enum refers to its data
  type (`ref`); a single field of an enum type is marked `always_set`.
- The attribute `steps` of a method marks where it creates a Protocol
  Buffers message with its generated builder: a step `creation` of the
  layer `protobuf` (`SdmapGrpcJava.Messages`).
- A class that builds stubs on a channel from a channel factory of the
  artifact (a method of another class that returns a `ManagedChannel` or
  `Channel` built with a constant target, such as `GrpcChannels.shop()`)
  `requests` the host of that target, as if it built the channel itself.

- Analyzer `grpc_fallback` (`SdmapGrpcJava.Fallback`): runs after the
  analyzers of the gRPC frameworks and links each stub call that none of
  them links (a channel from a bean, a parameter or another class, a
  target that is not a constant) to its gRPC method in the unknown
  namespace, `heuristic: true`, with the `lines` of the calls.

- `lines` on each of `grpc.requests` of a calling method and on its
  `requests` links: the source lines of its stub calls, so that outputs
  place the call among the method's steps.
- The `requests` links of gRPC stubs name the channels they go through
  (`clients`, the setup component `grpc_java channel <target>`), so that
  the client interceptors of a channel run on its calls.
- gRPC messages: the analyzer reads the `FileDescriptorProto` that each
  generated outer class (`…Proto`) embeds, with `sdmap_protobuf_wire`, and
  adds a `data_type` for each message and enum (key `grpc <full name>`,
  attribute `grpc` with `kind`, `name`, `file` and `fields` or `values`,
  attribute `java` with the generated `class`), representing the message
  class, its builder, its anonymous nested classes and its `…OrBuilder`
  interface. Each operation it creates `carries` its request and response
  message. The outer classes are a `descriptors` thing of the gRPC setup.
  The gRPC methods it records (`grpc` of implementing, stub and calling
  methods) name their `request` and `response` message. A descriptor that
  cannot be read is a warning (`invalid_descriptor`).
- Interceptors that plain grpc-java code applies: an `interceptor` in the
  setup of gRPC for each class passed to `ServerInterceptors.intercept`,
  `ClientInterceptors.intercept` or a builder's `intercept`, with
  `intercepts` links to the services or channels it applies to (`global`
  for a server builder's, `order` where the call fixes it), marked
  heuristic.
- A gRPC service `component` (`framework: "grpc"`, stereotype
  `grpc_service`) for each class with methods registered with a server builder; it represents
  the class's bean (or the class), so the gRPC level shows one box per
  service.
- The setup of gRPC that plain grpc-java code builds: a `server` for the
  methods that register services with a server builder, a `channel` for
  each constant target, and a `stub` for each stub class built with a stub
  factory, each representing the methods that build it.
- Analyzer `grpc_java`: reads the classes that protoc's grpc-java plugin
  generates (also from bundled libraries), marks generated code,
  implementations of services and calls of stubs with the gRPC methods
  they stand for, and links services and clients that plain grpc-java
  code sets up itself to `operation` contracts of the technology `grpc`.
  Each recorded stub call names its stub class (`grpc.requests[].stub`),
  so that framework analyzers can tell which channel the stub uses.

### Changed

- Links no longer carry `heuristic` for
  operations of services, and requests of a channel with one host.
- The analyzers `grpc_java` and `grpc_fallback` take far less time for
  applications with many generated classes: they look up the classes of a
  message, the stub calls of a request and the registered services instead of
  searching all of them each time, and read the application's own classes in
  parallel. The result does not change.
- Requests name the stub calls that make them (`nodes`).
- A gRPC method is named without the package of its service
  (`Greeter/Chat` instead of `io.sdmap.greeter.v1.Greeter/Chat`), as its
  `short_name`. Keys, ids, links and the attribute `contract` are
  unchanged.
- The analyzer reads the bundled libraries of an artifact in parallel; its
  result does not change.
- Renamed the Mix application `sdm_grpc_java` to `sdmap_grpc_java` and its modules from
  `SdmGrpcJava` to `SdmapGrpcJava`.

- The `descriptors` setup thing, now named "gRPC generated code", also
  represents the generated service classes (`…Grpc`), and with them their
  stubs and service bases, so that diagrams show generated code behind it
  instead of in the artifact's code.

- gRPC interceptors are linked from their own `interceptCall` method
  where the class declares it (else from the interceptor as before), with
  `mechanism: pipeline`, `phase: around` and `binding`, so chains follow
  the interceptor's code.
- Interceptor `intercepts` links carry `stage: transport`.
- A stub call `requests` the host of a channel only if the calling class
  builds the stub itself, no longer whenever any class of the artifact
  builds stubs of that service on a channel with a constant target.

### Fixed

- Code that the analyzer fails on leaves out only the control flow of its method, with the
  error `unreadable_code`. It ended the analyzer.
- A request through a method reference that runs only for a value or an
  element, as in `orders.forEach(stub::place)`, has `runs: possible`.
- An interceptor given to `ServerInterceptors.intercept` applies only to the
  service of that call, no longer also to the services that the method
  creates before it. One interceptor given with several services applies to
  each of them, and a helper method that applies interceptors is followed to
  its callers (`SdmapGrpcJava.Interceptions`).
- The target of a channel is followed through helpers, branches, results
  and fields, and belongs to the class that decides it, such as the caller
  of `ManagedChannel open(String target)`. Before, only a constant at the
  channel builder counted.
- A string passed to a call that computes the channel target, such as
  `forTarget(System.getenv("SHOP_TARGET"))`, is no longer taken as the
  target.
