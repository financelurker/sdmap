<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Thymeleaf plugin (`sdmap_thymeleaf`)

A dialect of the [HTML analyzer](../html/) (`SdmapSdk.Dialect`, language
`html`): it reads what the attributes of Thymeleaf's standard dialect say
about the user interface of a template. Attributes are written `th:x` or
`data-th-x`. Expressions are only read, never evaluated: SpEL in `${…}`
is not interpreted, and what needs evaluating is reported instead of
guessed.

| Plugin | Type | Does |
|---|---|---|
| `SdmapThymeleaf.Dialect` | dialect `thymeleaf` (in `html`, prefixes `th:`, `data-th-`) | Addresses of link expressions, bindings, fragments and includes, conditions, repetition, message keys and diagnostics |

| Attribute | Result |
|---|---|
| `th:href` (links), `th:action` (forms), `th:formaction` (buttons) | The address of a link expression `@{…}` replaces the markup's. Path variables stay patterns (`@{/owners/{id}(id=${owner.id})}` is `GET /owners/{}`), parameters are the query and are left out, `~/` is the server's root, a segment that is only `__${…}__` is a variable (heuristic), other hosts are only requested. Anything else (relative paths, `${…}`, concatenation, `\|…\|`) is `unresolved_address` with the expression as written |
| `th:method`, `th:formmethod` | The method of a form's address; `put`, `patch` and `delete` as with a hidden `_method` |
| `th:object`, `th:field` | Bindings `object` and `field` by name; their classes and fields come from the [Spring integration](../thymeleaf_spring/) |
| `th:fragment` | A fragment: the HTML analyzer records it once, as a shared area |
| `th:replace`, `th:insert`, `th:include`, `th:substituteby` | An include of `~{template :: name}`; the template's key is `prefix` + name + `suffix`. A markup selector (`#id`), a whole template or an expression is `unresolved_fragment`, except a bare `${p}` naming a parameter of the fragment around it (a layout's slot for the caller's content) |
| `th:if`, `th:unless`, `th:case` / `th:each` | The node and everything in it, up to its fragment, is `conditional` / `repeated`; so are includes there |
| `th:text`, `th:utext`, a button's `th:value` with `#{key}` | `label_key`, and as `label` the key's text in the default bundle if it has the key (otherwise the integration with Spring may give it from `spring.messages.basename`). `<label for>` passes them to its field |
| `th:on…` | `script_not_analyzed` |
| Other attributes of the standard dialect | Nothing |
| Anything else | `unknown_dialect_attribute`, once per name and document |

A document is a **fragment document**, and no screen of its own, if it
defines a fragment and every element of its `<body>` is in a fragment or
holds one, such as a layout or a file of fragments. A page that defines
a fragment besides its own content stays a screen.

The message bundle is read through the HTML analyzer from the same
artifact; only the default bundle (`<basename>.properties`), never a
language variant.

## Options

| Option | Default | Meaning |
|---|---|---|
| `prefix` | `"templates/"` | Prefix of a template name's document key, as Spring Boot's |
| `suffix` | `".html"` | Suffix of a template name's document key |
| `messages` | `["messages"]` | Base names of the message bundle below the classpath root; the first the artifact has is read |

```json
"dialects": [{"type": "thymeleaf", "options": {"messages": ["messages/messages"]}}]
```

## Limits

- Parameterized fragments are recorded once: a fragment whose links are
  built from its parameters (`@{__${link}__}`) has unresolved addresses,
  whatever its callers pass.
- The Layout Dialect (`layout:decorate`) is not read.
- A form without `th:action` sends to its page's own URL, which only the
  [Spring integration](../thymeleaf_spring/) knows; so do relative links.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
