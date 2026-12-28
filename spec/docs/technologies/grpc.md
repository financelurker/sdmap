<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `grpc`

Remote procedure calls with [gRPC](https://grpc.io/), in any language.
Concept: `call`; contract type: `operation`. All four kinds of gRPC
methods are calls: unary, server streaming, client streaming and
bidirectional streaming. A call returns, even if it returns a stream; the
attribute says which kind it is.

**Namespace:** the service that serves the method, as a name, or `null`
if it is not known. As for [`http`](http.md), the serving side names
itself (in Spring Boot, `spring.application.name`), and the requesting
side uses the host of the channel target it calls, after placeholders are
resolved by the rules for
[configuration values](../data-model.md#configuration-values). The host of
a target is read as follows (reference implementation:
`SdmapSpec.Contract.grpc_namespace/1`):

- A target is a [gRPC name](https://github.com/grpc/grpc/blob/master/doc/naming.md),
  `scheme:[//authority/]endpoint`, or `host:port` without a scheme.
- With an authority and an endpoint, the endpoint names the host
  (`dns:///orders.shop.svc:443`, `discovery:///billing`); with an
  authority only, the authority does (`static://inventory:9090`).
- The host is written in lower case, without user info, port, brackets
  around an IPv6 address, query and fragment. A list of addresses
  (`ipv4:10.0.0.2:50051,10.0.0.1`) gives its hosts, sorted and joined with
  commas.
- Local transports (`unix:`, `unix-abstract:`, `vsock:`, `in-process:`,
  `inprocess:`, `self:`), a placeholder that cannot be resolved and an
  empty target have no namespace.

Where the serving side does not name itself, or is reached under other
names, the names of the map's `services` stand for it across maps (see
[Contracts across maps](../map-references.md#contracts-across-maps)).

Since the address names the service fully, a gRPC method of unknown
namespace (`null`) meets the gRPC methods of the same address in any
namespace, by a `matches` link with `basis: namespace` (see
[matching contracts](../data-model.md)): a request whose channel target
the code does not tell may reach any service of the map that serves the
method, and a server that does not name itself may serve any client.

**Address:** the full method name as the `.proto` file defines it: the
proto package, a dot, the service name, `/` and the method name, such as
`helloworld.Greeter/SayHello` (`SdmapSpec.Contract.grpc_address/2`). Case is
kept. It is the name that gRPC sends on the wire, and the one that code
generated for any language carries (in Java, `SERVICE_NAME` and the
`@RpcMethod` annotation of the generated `*Grpc` class), so that a client
in one language and a server in another meet at the same contract.

**Attribute `grpc`:**

| Member | Meaning |
|---|---|
| `service` | The full service name, such as `helloworld.Greeter` |
| `method` | The method name, such as `SayHello` |
| `streaming` | `unary`, `server` (the server sends a stream), `client` (the client sends a stream) or `bidi` (both); left out if not known |

## Abstractions

These elements describe gRPC above the code, for viewers that show gRPC
without the generated and wiring code. The analyzer that links a service
or client (see the analyzers' "one source for each statement") creates
them; elements that several analyzers need have fixed keys, so that each
arrives at the same id and later ones link to it instead of creating it
again.

**Service.** A `component` with `framework: "grpc"`, stereotype
`grpc_service`, layer `grpc` and the key `grpc <class name>` (not the class
name, which a Spring bean of the class has). Its attribute `grpc` holds the
`services` that the class implements, sorted. It `represents` the
component that represents the class (such as a Spring bean), if there is
one, else the class: a service implementation is the service as a whole,
and its other members are its internals. So the gRPC level shows one box
per service, a framework's level its bean, and the code level its class.

**Setup.** The [setup](../data-model.md#setup) of the technology `grpc`
(`setup grpc`) holds what the code or a framework builds, each a
`component` with `setup.kind`:

| Kind | What | `setup` members besides `kind` |
|---|---|---|
| `server` | A gRPC server | `port` (as configured, possibly a placeholder's default), `side: "server"` |
| `channel` | A channel to a target | `name` (the framework's channel or client name, if any), `target` (as configured), `namespace` (by `grpc_namespace`) |
| `stub` | A stub bean built on a channel | `stub` (the stub class) |
| `interceptor` | A server or client interceptor | `side` (`server` or `client`) |
| `descriptors` | The generated classes of the artifact other than messages: the descriptor classes (`…Proto`) and the service classes (`…Grpc`, with their nested stubs and service bases) | none |

Configuration values carry `resolved_from` as contracts do, with the
member as `part` (such as `port` or `target`). Interceptors
link with `intercepts` to the services or channels they apply to.

**Messages.** Each message and enum of a `.proto` file is a `data_type`
with layer `grpc` and the key `grpc <full name>`, such as
`grpc helloworld.HelloRequest`. Its attribute `grpc` holds `kind`
(`message` or `enum`), `name` (the full name), `file` (the `.proto` file)
and, for a message, `fields`, each with `name`, `number`, `type` (a scalar
type such as `string`, or the full name of a message or enum), `label`
(`optional`, `repeated` or `map`, and `required` in proto2) and, for a
map, `key_type`. A field whose type is a message or enum (for a map, that
of its values) has `ref`, the key of that data type without `grpc `; the
map need not hold it (`google.protobuf.Timestamp`). `always_set: true`
marks a field with label `optional` whose type is an enum: reading it
gives a value also when the message holds none. For an enum,
`values`, each with `name` and `number`. Fields and values keep the order
of the `.proto` file. The `data_type` represents the classes generated for
it (in Java the message class with its builder, and its `…OrBuilder`
interface when that is a class of its own); in Java, its attribute
`java` names the generated `class` and, for a message, its `builder`, the
class that creates its objects, so that outputs find them also when the
map does not hold them (such as generated code in a bundled library). Each gRPC `operation` has a
`carries` link to its request message (`role: "request"`) and to its
response message (`role: "response"`). The names come from the descriptor
that the generated code holds, never from class names.

