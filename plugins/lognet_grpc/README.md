<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# LogNet plugin (`sdmap_lognet_grpc`)

Adds the gRPC services that LogNet's
[grpc-spring-boot-starter](https://github.com/LogNet/grpc-spring-boot-starter)
(`org.lognet`, Maven group `io.github.lognet`) registers to the map, as
contracts of the technology [`grpc`](../../spec/docs/technologies/grpc.md).
It builds on the `jar` analyzer and on the enrichments of the
[`grpc_java`](../grpc_java/) analyzer, and reads the application's Spring
configuration files through [`sdmap_spring_config`](../../libs/spring_config/):
those of the applications that bundle the JAR, or else its own.
Nothing in the JAR is executed or loaded.

| Plugin | Type | Does |
|---|---|---|
| `SdmapLognetGrpc.Analyzer` | analyzer `lognet_grpc` (requires `jar`, `grpc_java`) | Links the services that LogNet registers |

## What it finds

| Link | From |
|---|---|
| `exposes` to an `operation` (technology `grpc`) | The implementing methods (as `grpc_java` marks them) of classes annotated `@GRpcService` (`org.lognet.springboot.grpc`). Namespace: `spring.application.name`, per profile, with `resolved_from` |

Each such class also gets a gRPC service `component` (`framework:
"grpc"`, stereotype `grpc_service`) that represents the class's bean, or
the class if it has none (see the spec's [gRPC abstractions](../../spec/docs/technologies/grpc.md#abstractions)).

The [setup](../../spec/docs/data-model.md#setup) of gRPC holds the
`server` that LogNet builds, with the `port` of `grpc.port` (default 6565)
in the configuration without a profile, and an `interceptor` for each
class or bean method annotated `@GRpcGlobalInterceptor`, linked with
`intercepts` (`stage: transport`, `mechanism: pipeline`, `phase: around`, `binding: global`, from the class's own `interceptCall` method, else from the interceptor) to every service that keeps
`applyGlobalInterceptors`, and for each class that
`@GRpcService(interceptors = …)` names, linked to that service; `order`
comes from `@Order`.

LogNet sets up no clients: its users build channels with plain grpc-java
(`ManagedChannelBuilder.forAddress(…)`), which the `grpc_java` analyzer
links when the target is a constant.

## One source for each statement

This analyzer links only what LogNet registers. It never links a method
that an earlier analyzer already linked to the same gRPC method, and never
a bean without `@GRpcService`, which LogNet does not register (Spring
gRPC's beans are the `spring` analyzer's). An operation that an earlier
analyzer created is linked, not created again.

An application and the JARs that only it bundles, if these are `jar` sources of
the map too, are analyzed as one, so nothing depends on which class is in which
JAR. A JAR that several applications bundle is analyzed on its own.

## Options

The analyzer starts on its own after `grpc_java` when the JAR bundles a
library of the Maven group `io.github.lognet` or has classes annotated
`@GRpcService`. It accepts the options `max_entries`, `max_entry_size`,
`max_total_size` and `max_ratio`, as the `jar` analyzer does; they limit
the reading of the configuration files.

```json
{"analyzers": [{"type": "lognet_grpc", "enabled": false}]}
```

## Test fixture

`../jar/test/fixtures/lognet-app/` holds a small Spring Boot app with
LogNet services and a plain grpc-java client, built on the generated code
of `../jar/test/fixtures/grpc-app/`. Rebuild or verify the JAR with JDK 21:

```sh
../jar/test/fixtures/lognet-app/build.sh          # rebuild
../jar/test/fixtures/lognet-app/build.sh --check  # compare with a fresh build
```

After a change to the analyzer, update the golden file with
`SDMAP_UPDATE_GOLDEN=1 mix test` and review its diff.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
