<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JavaScript plugin (`sdmap_js_analyzer`)

An analyzer for the JavaScript in HTML event handlers. It runs after the
[HTML analyzer](../html/), which marks the code of `on…` attributes and
`javascript:` URLs as `embedded_code` of the language `js`. It reads the
code from the file the entry names, through the file's source
(`SdmapSdk.Analyzer.file_reader/2`), so it knows no way of packaging
files. The code is parsed with [`sdmap_js`](../../libs/js/) and never
run.

| Plugin | Type | Does |
|---|---|---|
| `SdmapJsAnalyzer.Analyzer` | analyzer `js` (after `html`) | Interactions and requests of event handlers |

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

## Options

None. A JAR is read within the limits of its connector.

## Limits

- Only handlers are read; scripts and the bodies of functions are not.
- A function of the same name is the same interaction on every page of
  the application.
- Handlers in `th:on…` (Thymeleaf) and `hx-on…` (htmx) are not read.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
