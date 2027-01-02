<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JavaScript plugin (`sdmap_js_analyzer`)

Two analyzers: one for the [code of a project](#the-code-of-a-project) in
TypeScript or JavaScript, and one for the JavaScript in HTML event handlers. The code is
parsed with [`sdmap_js`](../../libs/js/) and never run.

| Plugin | Type | Does |
|---|---|---|
| `SdmapJsAnalyzer.Code` | analyzer `js_code` (after `npm`) | Folders, files, classes, interfaces, types and functions of a project, and what uses what |
| `SdmapJsAnalyzer.Analyzer` | analyzer `js` (after `html`) | Interactions and requests of event handlers |

## The code of a project

`js_code` starts with the files that the [npm analyzer](../npm/) names as the
start of an application or library, and follows their imports as the TypeScript
compiler and the bundlers do: relative paths, `paths` and `baseUrl` of
`tsconfig.json`, packages of the same workspace, files that the build
replaces, `export * from`, `import(…)` and workers, `rootDirs`, `moduleSuffixes`,
`customConditions` and the `imports` of `package.json`. The specification says what
is then [in the map](../../spec/docs/data-model.md#attributes-of-javascript-and-typescript-elements).

It also links each application to the packages that its code imports, if its
`package.json` does not tell.

- A file that nothing imports, such as a test, is left out. The artifact names the
  first ones.
- Calls, functions within functions, and types that the code does not write are not
  in the map yet.
- What Angular does with the code is not read yet.
- For each construct that the map leaves out, such as `if` or `HttpClient`, the artifact says how
  often the code has it and where first. [`priv/catalog/typescript.tsv`](priv/catalog/typescript.tsv) lists
  every construct and what the map does with it. Members, such as `subscribe`, are not counted, as
  they depend on the type of their object.

## Event handlers

`js` runs after the
[HTML analyzer](../html/), which marks the code of `on…` attributes and
`javascript:` URLs as `embedded_code` of the language `js`. It reads the
code from the file the entry names, through the file's source
(`SdmapSdk.Analyzer.file_reader/2`), so it knows no way of packaging
files.

| Handler code | Result |
|---|---|
| A call of a function of the page, such as `confirmDelete(this.dataset.id)` | The element offers the `web` interaction `script confirmDelete`. The function's body is not read. Not if the handler goes with the element's own link or submit, unless it cancels it (`return false`, `event.preventDefault()`) |
| `location.href = '/owners/find'`, `location.assign(…)`, `location.replace(…)`, `window.open(…)` with a constant path | The element offers `GET /owners/find` and requests the `http` operation. Another host's URL is only requested; any other URL is `unresolved_address` |
| Calls of browser objects (`window.print()`, `console.log(…)`, `event.stopPropagation()`) | Nothing |
| `fetch`, `XMLHttpRequest`, anything it cannot read | `script_not_analyzed` with the attribute's name |
| `<script>` elements and external scripts | `script_not_analyzed` |

The offers carry the handler's event (`click` for `onclick`) as `event`.
Diagnostics are added to the nearest screen or area of the element.

For example, in a template of a Spring Boot JAR:

```html
<button type="button" onclick="confirmDelete(1)">Delete Owner</button>
<button type="button" onclick="location.href = '/owners/find'">Back to search</button>
```

the first button offers `script confirmDelete`, the second
`GET /owners/find`, which the `ui` analyzer leads to the screen its
controller shows.

### Options

None. A JAR is read within the limits of its connector.

### Limits

- Only handlers are read; scripts and the bodies of functions are not.
- A function of the same name is the same interaction on every page of
  the application.
- Handlers in `th:on…` (Thymeleaf) and `hx-on…` (htmx) are not read.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
