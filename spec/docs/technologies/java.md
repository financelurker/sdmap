<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `java`

The public API of Java code: the methods and constructors that code in
another artifact can call. Concept: `call`; contract type: `operation`.

A method or constructor is part of the API if it is `public` or
`protected` (but not `protected` in a `final` class), not synthetic and
not a bridge method, and its class is `public`, not synthetic, and, if it
is nested, nested only in `public` classes. Static initializers are not
part of it. An inherited method is part of the API of the class that
declares it.

**Namespace:** the Maven coordinates of the artifact without version,
`group:artifact` (such as `org.example:shop-core`), or `null` if the
artifact does not name them. Two versions of a library offer the same
contract for a method they both have.

**Address:** the class, `#`, the method name and its descriptor, in the
form of the JVM: the class with dots, such as
`com.example.Owners#find(Ljava/lang/String;)Ljava/util/List;`; a
constructor is named `<init>`. The descriptor tells overloaded methods
apart and does not depend on the source code. The reference
implementation is `SdmapSpec.Contract.java_address/3`.

The code that offers the API `exposes` its contract: a link from the
method to the operation.

Code `requests` the contract of a method that it calls in another
artifact. An analyzer that knows a framework MAY also link code that
reaches a method only through the framework, such as a login that lets
Spring Security call the application's `UserDetailsService`: a `requests`
link to the method's contract, with `heuristic: true` where the
framework's setup is not read.

**Attribute `java`:**

| Member | Meaning |
|---|---|
| `class` | The class, with dots |
| `method` | The method name (`<init>` for a constructor) |
| `descriptor` | The method descriptor |
| `access` | `public` or `protected` |
| `static` | `true` for a static method; left out otherwise |
| `deprecated` | `true` if the method or its class is annotated `@Deprecated`; left out otherwise |
| `exported` | Whether the class's package is exported to all modules by the artifact's module descriptor (`module-info.class`, an `exports` without `to`); left out if the artifact has none |

## Exposed contracts

Every artifact offers its API, also an application that no other
artifact uses as a library. So the contracts of a map that are its
**exposed** entry points are its `operation`, `channel` and `trigger`
contracts of technologies other than the APIs of code, `java` and
[`beam`](beam.md), or, if it has none, its contracts of those: the map is
then a library, whose entry points are its API. Queries and outputs list
the exposed contracts unless they are asked for `java` or `beam`
contracts; the reference implementation is `SdmapSpec.Contract.exposed/2`.
