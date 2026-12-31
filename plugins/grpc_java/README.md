<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# grpc-java plugin (`sdmap_grpc_java`)

Adds the gRPC services and clients of Java code that uses
[grpc-java](https://github.com/grpc/grpc-java) to the map, as contracts of
the technology [`grpc`](../../spec/docs/technologies/grpc.md). It builds on
the `jar` analyzer and reads class files through
[`sdmap_java_archive`](../../libs/java_archive/). Nothing in the JAR is
executed or loaded.

| Plugin | Type | Does |
|---|---|---|
| `SdmapGrpcJava.Analyzer` | analyzer `grpc_java` (requires `jar`) | Maps the generated `*Grpc` classes to gRPC methods; marks implementations and calls; links services and clients that plain grpc-java code sets up |

gRPC is a technology, not a Java library: this plugin knows grpc-java only.
Frameworks on top of it (Spring gRPC, grpc-spring, LogNet) and other
languages get plugins of their own, which produce the same contracts.

## What it reads

protoc's grpc-java plugin generates a class `<Service>Grpc` per service.
Its descriptor methods (`getSayHelloMethod()`) carry `@RpcMethod` with the
full method name and the kind of call; its stubs (`…Stub`,
`…BlockingStub`, `…BlockingV2Stub`, `…FutureStub`) and service bases
(`AsyncService`, `…ImplBase`) call them. The analyzer reads these classes
from the artifact itself, and, if the artifact's code refers to generated
classes it does not hold, from the libraries bundled below `BOOT-INF/lib/`
or `WEB-INF/lib/` (only those classes, with the archive limits below).
Names come from the bytecode, never from Java names, since the proto
package and the Java package usually differ. Generated code older than
grpc-java 1.14 (without `@RpcMethod`) is not recognized.

## What it finds

| Element, link or enrichment | From |
|---|---|
| Layer `grpc`, attribute `grpc` (`generated`, `service`) | The generated classes of the artifact |
| Attribute `grpc` (`role`: `descriptor`, `stub`, `service`; `address`, `streaming`) | Their methods that stand for a gRPC method |
| Layer `grpc`, attribute `grpc` (`implements`) | Classes that extend `…ImplBase` or implement `AsyncService`, directly or through other classes |
| Layer `grpc`, attribute `grpc` (`role: "implementation"`, `address`, `streaming`) | Their methods that override a method of the service base |
| Attribute `grpc` (`requests`: `address`, `streaming`, `stub`, `synchronous`) | Methods that call stub methods |
| Attribute `steps` (a step `creation` of the layer `protobuf`) | Methods that create a message of the artifact's `.proto` files with its generated builder (`newBuilder()`, setters, `build()`) |
| Attribute `grpc` (`services`) | Bundled libraries that hold generated classes |
| `operation` (technology `grpc`, namespace `null`), `exposes` | Implementations in a class whose constructor is called before `addService` on a server builder in the same method, or in a super class of one |
| `component` (`framework: "grpc"`, stereotype `grpc_service`, key `grpc <class>`), `represents` | Each class with exposing methods: a gRPC service that represents the class (see the spec's [gRPC abstractions](../../spec/docs/technologies/grpc.md#abstractions)) |
| `component` (`framework: "grpc_java"`, layer `setup`, attribute `setup`), `represents` | The [setup](../../spec/docs/data-model.md#setup) of gRPC that plain grpc-java code builds: a `server` (methods that call `addService` on a server builder), a `channel` per target passed to a channel builder, if it is a constant or a request goes through it (with `target` and `namespace`), a `stub` per stub class built with a stub factory; each represents the methods that build it (a method that builds a channel and a stub by the channel). An `interceptor` for each own class passed to `ServerInterceptors.intercept`, `ClientInterceptors.intercept` or a builder's `intercept`, representing the class, with `intercepts` links (heuristic, `stage: transport`, `mechanism: pipeline`, `phase: around`, from the class's own `interceptCall` method, else from the interceptor) to the services or channels it applies to (`global` for a server builder's, `order` where the call fixes it). A `descriptors` thing, "gRPC generated code", for the outer classes (`…Proto`) that hold the descriptors of the artifact's `.proto` files and the generated service classes (`…Grpc`). The setup of the artifact and of gRPC are created if the map does not have them |
| `data_type` (layer `grpc`), `represents`, `carries` | Each message and enum of the `.proto` files whose descriptors the generated code embeds (read with [`sdmap_protobuf_wire`](../../libs/protobuf_wire/), never by loading the class): key `grpc <full name>`, attribute `grpc` with `kind`, `name`, `file` and `fields` (`name`, `number`, `type`, `label`, `key_type` for maps) or `values`, attribute `java` with the generated `class`. It represents the message class, its builder, its anonymous nested classes and its `…OrBuilder` interface, if the artifact holds them. Each operation this analyzer creates `carries` its request and response message |
| `operation` (technology `grpc`), `requests` (`heuristic: true` with several targets) | Calls of stubs that the calling class builds with `newStub`/`newBlockingStub`/`newBlockingV2Stub`/`newFutureStub`, if that class also decides the target of a channel builder, itself or as an argument to a method that builds the channel (`ManagedChannelBuilder`, `NettyChannelBuilder`, `OkHttpChannelBuilder`: `forTarget`, `forAddress`; `Grpc.newChannelBuilder…`) or calls a channel factory of the artifact (a method returning a `ManagedChannel` or `Channel` that does so); the target is followed through the code (`SdmapJavaFlow.Texts`); the namespace is the target's host, `lines` the source lines and `nodes` the `call` nodes of the stub calls |

## One source for each statement

Analyzers of frameworks built on grpc-java describe the same code. So
that they never contradict this one, each statement has one source: this
analyzer alone says what generated methods stand for, what a class
implements and what a method calls (as enrichments, which no later
analyzer can change), and it links only what plain grpc-java code sets up
completely itself. A service that a framework registers, and a stub that a
framework injects or builds on a channel the framework provides, are
linked by the framework's analyzer only. Where the analyzer cannot see the
channel, it makes no link rather than one with an unknown namespace.

An application and the JARs that only it bundles, if these are `jar` sources of
the map too, are analyzed as one, so nothing depends on which class is in which
JAR. A JAR that several applications bundle is analyzed on its own.

## Options

The analyzer starts on its own after `jar` when the JAR bundles a library
of the Maven group `io.grpc` or holds generated gRPC classes or classes
that use them. It accepts the options `max_entries`, `max_entry_size`,
`max_total_size` and `max_ratio`, as the `jar` analyzer does; they apply to
the artifact and to each bundled library it reads.

```json
{"analyzers": [{"type": "grpc_java", "enabled": false}]}
```

## Test fixture

`../jar/test/fixtures/grpc-app/` holds a small app with plain grpc-java
services and clients. Its `*Grpc.java` files were generated by protoc from
the `.proto` files there; the generated code of one service sits in a
bundled module JAR. Rebuild or verify the JAR with JDK 21:

```sh
../jar/test/fixtures/grpc-app/build.sh          # rebuild
../jar/test/fixtures/grpc-app/build.sh --check  # compare with a fresh build
```

After a change to the analyzer, update the golden file with
`SDMAP_UPDATE_GOLDEN=1 mix test` and review its diff.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
