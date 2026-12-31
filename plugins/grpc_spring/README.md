<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# grpc-spring plugin (`sdmap_grpc_spring`)

Adds the gRPC services and clients that
[grpc-spring](https://github.com/grpc-ecosystem/grpc-spring) (`net.devh`,
the `grpc-spring-boot-starter`) sets up to the map, as contracts of the
technology [`grpc`](../../spec/docs/technologies/grpc.md). It builds on the
`jar` analyzer and on the enrichments of the
[`grpc_java`](../grpc_java/) analyzer, and reads the application's Spring
configuration files through [`sdmap_spring_config`](../../libs/spring_config/):
those of the applications that bundle the JAR, or else its own.
Nothing in the JAR is executed or loaded.

| Plugin | Type | Does |
|---|---|---|
| `SdmapGrpcSpring.Analyzer` | analyzer `grpc_spring` (requires `jar`, `grpc_java`) | Links the services that grpc-spring registers and the stubs it injects |

## What it finds

| Link | From |
|---|---|
| `exposes` to an `operation` (technology `grpc`) | The implementing methods (as `grpc_java` marks them) of classes annotated `@GrpcService` (`net.devh.boot.grpc.server.service`) and of classes that a `@GrpcService` bean method returns. Namespace: `spring.application.name` |
| `requests` to an `operation` (technology `grpc`) | Methods that call a stub that grpc-spring injects. The client name comes from the class's `@GrpcClient("name")` fields, setters or parameters of the stub's type; else from its `@GrpcClient` channels (`Channel`, `ManagedChannel`) if the class builds stubs of that service; else from the `@GrpcClientBean`s that declare a bean of the stub's type. Namespace: the host of `grpc.client.<name>.address`, else of `grpc.client.GLOBAL.address`, else the client name |

Each class with exposing methods also gets a gRPC service `component`
(`framework: "grpc"`, stereotype `grpc_service`) that represents the class's
bean, or the class if it has none (see the spec's [gRPC abstractions](../../spec/docs/technologies/grpc.md#abstractions)).

The [setup](../../spec/docs/data-model.md#setup) of gRPC holds what
grpc-spring builds, with the configuration without a profile: the
`server`, with the `port` of `grpc.server.port` (default 9090), and a
`channel` per client name, with its address as `target` and its
`namespace`. It also holds an `interceptor` (with `side`) for each class
or bean method annotated `@GrpcGlobalServerInterceptor` or
`@GrpcGlobalClientInterceptor`, linked with `intercepts` (`stage: transport`, `mechanism: pipeline`, `phase: around`, `binding: global`, from the class's own `interceptCall` method, else from the interceptor)
to every service or client channel, and for each class that
`@GrpcService(interceptors = …)` or `@GrpcClient(interceptors = …)` names,
linked to that service or channel; `order` comes from `@Order`.
Interceptors named by bean (`interceptorNames`) are not resolved.

Placeholders in the configuration are resolved per profile; each distinct
namespace gets its own operation, whose `resolved_from` names the keys it
came from. If one class has several clients of the stub's type, the
bytecode does not tell which one a call uses: the call gets a link to each,
with `heuristic: true`. Values of secret keys are never used.

## One source for each statement

`grpc_java` alone says what generated methods stand for, what a class
implements and what a method calls, and it links only what plain
grpc-java code sets up completely itself. This analyzer links only what
grpc-spring registers or injects. It never links a method that an earlier
analyzer already linked to the same gRPC method, and it leaves classes of
other frameworks (such as Spring gRPC's `@GrpcService`, which the `spring`
analyzer handles) alone. An operation that an earlier analyzer created is
linked, not created again.

An application and the JARs that only it bundles, if these are `jar` sources of
the map too, are analyzed as one, so nothing depends on which class is in which
JAR. A JAR that several applications bundle is analyzed on its own.

## Options

The analyzer starts on its own after `grpc_java` when the JAR bundles a
library of the Maven group `net.devh` or has classes, methods or fields
with grpc-spring annotations. It accepts the options `max_entries`,
`max_entry_size`, `max_total_size` and `max_ratio`, as the `jar` analyzer
does; they limit the reading of the configuration files.

```json
{"analyzers": [{"type": "grpc_spring", "enabled": false}]}
```

Not covered yet: services registered through custom annotations that carry
`@GrpcService`, and client names that are not constants.

## Test fixture

`../jar/test/fixtures/grpc-spring-app/` holds a small Spring Boot app with
grpc-spring services and clients, built on the generated code of
`../jar/test/fixtures/grpc-app/`. Rebuild or verify the JAR with JDK 21:

```sh
../jar/test/fixtures/grpc-spring-app/build.sh          # rebuild
../jar/test/fixtures/grpc-spring-app/build.sh --check  # compare with a fresh build
```

After a change to the analyzer, update the golden file with
`SDMAP_UPDATE_GOLDEN=1 mix test` and review its diff.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
