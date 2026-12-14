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
[configuration values](../data-model.md#configuration-values). Within a
cluster, where a service is reached by its name, both are the same.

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
- a configuration placeholder `${…}` stays as written.

So `@GetMapping("/owners/{ownerId}/")` in Java and
``http.get(`/owners/${id}`)`` in TypeScript (after the analyzer has turned
the template expression into a variable) both have the address
`GET /owners/{}`. The method `ANY` stands for a mapping without a method.
The reference implementation is `SdmSpec.Contract.http_address/2`.

**Attribute `http`:**

| Member | Meaning |
|---|---|
| `method` | The HTTP method |
| `path` | The path as written in the code, such as `/owners/{ownerId}` (of the first spelling, by path, if several spellings have the same address) |
| `produces`, `consumes` | Media types, sorted, of an operation the code serves |
| `service` | The service as written in the code that requests the operation |
