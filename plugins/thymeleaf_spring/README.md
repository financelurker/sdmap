<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Thymeleaf with Spring plugin (`sdmap_thymeleaf_spring`)

A dialect of the [HTML analyzer](../html/) (`SdmapSdk.Dialect`, language
`html`) that joins Thymeleaf templates with the Spring MVC code that
shows them. It owns no attribute prefix: it reads the `th:` attributes
that the [`thymeleaf`](../thymeleaf/) dialect owns and, read-only, what
the [`spring`](../spring/) analyzer found in the controllers
(`spring.views`, `spring.model`, the `http` operations they expose). It
applies only if the map has the library `thymeleaf-spring` (Maven group
`org.thymeleaf`, such as `thymeleaf-spring6`). Expressions are parsed
with [`sdmap_spel`](../../libs/spel/), never evaluated, and nothing is
guessed: what cannot be followed is left out.

| Plugin | Type | Does |
|---|---|---|
| `SdmapThymeleafSpring.Dialect` | dialect `thymeleaf_spring` (in `html`, no prefixes) | The page's URL, model objects and their fields, error display and message texts of Spring |

**The page of a template.** A template's view name is its key without
`spring.thymeleaf.prefix` and `spring.thymeleaf.suffix`. The handler
methods whose `spring.views` return that name, or that `renders` the
template, show it; the paths of the `http` operations they expose are
the URLs of the page. Since all of this is inferred, every result is
`heuristic`.

| Template | Result |
|---|---|
| `<form>` without `action` or `th:action` | Sends to its page: an address that replaces the one the markup could not resolve (`unresolved_address`), with the form's method, for each URL of the page |
| Relative `th:href`, `th:action` (`@{{id}/edit(id=…)}`, `@{__${owner.id}__/pets/new}`), relative `href`, `action` | Resolved against each URL of the page as a browser does |
| `th:object="${owner}"` on a form | The model attribute `owner` of the page's handlers (without flash attributes) and the class of its type: the form's interactions `carries` the class, with the fields of its `th:field`s as `input` and `name: owner` |
| `th:field="*{lastName}"` | The field `presents` the class with `edits: [lastName]` |
| `th:text`, `th:utext`, `th:value` with `${owner.lastName}` or `*{lastName}` | The element, or the screen or area around it, `presents` the class with `shows`; `th:each="pet : ${owner.pets}"` makes `${pet.name}` the path `pets.name` |
| `th:errors="*{lastName}"`, `th:errorclass`, `#fields.hasErrors('lastName')`, `#fields.errors('lastName')` | The element `presents` the class with `errors: [lastName]`: it shows the field's validation errors from the `BindingResult` |
| `th:text`, `th:utext`, a button's `th:value` with `#{key}`; `<label for>` | The key's text in the bundle of `spring.messages.basename` as the label, where the `thymeleaf` dialect has none |

A field path is recorded only if every part is a field of the class,
declared or inherited, and a step through a collection or an array has
a known item type.

The [`ui`](../ui/) analyzer then reads the views of the code that serves
a form: `Save owner` ends with `error` on the edit form again (with
validation feedback from the backend) or with `ok` on the page that the
redirect's target shows.

## Configuration of the application

The dialect reads `application.properties`, `application.yml` or
`application.yaml` (also below `config/`) of the artifact, in the
default profile, with Spring Boot's defaults:

| Property | Default | Use |
|---|---|---|
| `spring.thymeleaf.prefix` | `classpath:/templates/` | View name of a template; a prefix outside the artifact (`file:`) finds no page |
| `spring.thymeleaf.suffix` | `.html` | View name of a template |
| `spring.messages.basename` | `messages` | Base names of the message bundle, separated by commas; the first that has a key wins. Only the default bundle (`<basename>.properties`), never a language variant |

Values are used for the analysis only and never recorded in the map.

## Options

None. The dialect runs where it applies; to keep it from running:

```json
"dialects": [{"type": "thymeleaf_spring", "enabled": false}]
```

## Limits

- Only the default profile is read.
- Global errors (`#fields.hasAnyErrors()`, `#fields.errors('*')`) are not
  recorded, since they name no field.
- The `ui` analyzer finds a template by Spring's view name below
  `templates/`; with another `spring.thymeleaf.prefix`, views and
  templates do not meet there yet.
- Where the `thymeleaf` dialect's own bundle has a key, its text wins.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
