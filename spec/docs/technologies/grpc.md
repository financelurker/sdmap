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
`SdmSpec.Contract.grpc_namespace/1`):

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

**Address:** the full method name as the `.proto` file defines it: the
proto package, a dot, the service name, `/` and the method name, such as
`helloworld.Greeter/SayHello` (`SdmSpec.Contract.grpc_address/2`). Case is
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
