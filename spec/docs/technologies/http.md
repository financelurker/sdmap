<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `http`

HTTP requests, such as REST APIs. Concept: `call`; contract type:
`operation`.

**Namespace:** the service that serves the operation, as a name (such as
`inventory`), or `null` if it is not known. A name that the code gives as a
`${…}` placeholder that cannot be resolved is not a namespace. The serving
side names itself (in Spring Boot, `spring.application.name`); the
requesting side uses the host of the URL it requests, in lower case and
without port, after placeholders are resolved by the rules for
[configuration values](../data-model.md#configuration-values). The hosts
`localhost`, `127.0.0.1` and `[::1]` name no service: their namespace is
`null`. Within a
cluster, where a service is reached by its name, both are the same. Where
the serving side does not name itself, or is reached under other names, the
names of the map's `services` stand for it across maps (see
[Contracts across maps](../map-references.md#contracts-across-maps)).

The path of a requested operation includes the path of the base URL
(`http://inventory/v1` and `/items` give `/v1/items`), and the path of a
served operation includes the paths the deployment puts before it (in
Spring Boot, `server.servlet.context-path` and, for Spring MVC,
`spring.mvc.servlet.path`).

**Address:** the HTTP method in upper case, a space, and the canonical path:

- it starts with `/`, has no `/` at the end (except the path `/`), and no
  empty segments;
- query and fragment (from the first `?` or `#`) are left out;
- each path variable is written `{}`: a part in braces, with its name and
  any pattern (`{id}`, `{id:\d+}`), and a segment that starts with `:`
  (`:id`);
- adjacent `{}` become one; a wildcard `*` within a segment (Spring's
  path patterns) stays as written, and adjacent ones become one;
- a segment `**`, and a capture of the rest of the path such as Spring's
  `{*path}`, are written `**`: any number of segments, including none;
  repeated `**` become one;
- a configuration placeholder `${…}` stays as written.

So `@GetMapping("/owners/{ownerId}/")` in Java and
``http.get(`/owners/${id}`)`` in TypeScript (after the analyzer has turned
the template expression into a variable) both have the address
`GET /owners/{}`. The method `ANY` stands for a mapping without a method.
The reference implementation is `SdmapSpec.Contract.http_address/2`.

**Matching:** two operations of `http`
[match](../data-model.md#matching-contracts) by `pattern` if their
methods are the same (or one is `ANY`) and some path matches both paths,
with `{}` for a path variable (at least one character within one
segment), `*` for any text within one segment, also none, and `**` for
any number of segments (`SdmapSpec.Pattern.overlap/3`). So a request of
`GET /files/{}/{}` matches an operation served as `GET /files/**`. Paths
do not match by `suffix`.

**Attribute `http`:**

| Member | Meaning |
|---|---|
| `method` | The HTTP method |
| `path` | The path as written in the code, such as `/owners/{ownerId}` (of the first spelling, by path, if several spellings have the same address) |
| `produces`, `consumes` | Media types, sorted, of an operation the code serves |
| `service` | The service as written in the code that requests the operation |

**Setup.** The [setup](../data-model.md#setup) of the technology `http`
(`setup http`) holds the HTTP clients that the code builds, each a
`component` with `setup.kind`:

| Kind | What | `setup` members besides `kind` |
|---|---|---|
| `client` | A client that makes requests, such as a Spring `RestTemplate` bean or an OpenFeign `@FeignClient` interface | `name` (the client's name, such as its bean name or a Feign client's service), `class` (the client's class or interface) |
| `interceptor` | Code that a client runs round or before each request, such as a Spring `ClientHttpRequestInterceptor` or `ExchangeFilterFunction`, or a Feign `RequestInterceptor` | `side: "client"` |

Interceptors link with `intercepts` to the clients that register them,
with `order` as registered: `phase: around` for code that wraps the
request, `before` for code that only runs ahead of it (a Feign
`RequestInterceptor`). `binding: registration` marks an interceptor that
the client's own setup registers, `binding: global` one that applies to
every client of its kind (a Feign `RequestInterceptor` bean outside any
client's `configuration`); global ones come first. Spring's
`RestTemplateBuilder` runs its customizers (`binding: global`) after
what the client registers, and Feign adds the
interceptors named in configuration properties after its beans, those
for every client (`binding: global`) before those for one client
(`binding: registration`). The link starts at
the method that runs; for a lambda, which views leave out, at the method
that writes it. A `requests` link names the clients it goes
through in `clients`, so that a chain passes their interceptors
(rule 7).
