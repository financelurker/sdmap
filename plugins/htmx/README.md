<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# htmx plugin (`sdmap_htmx`)

A dialect of the [HTML analyzer](../html/) (`SdmapSdk.Dialect`, language
`html`): it reads the requests that [htmx](https://htmx.org/)
attributes send. Attributes are written `hx-x` or `data-hx-x`. URLs are
read as written, never evaluated.

| Plugin | Type | Does |
|---|---|---|
| `SdmapHtmx.Dialect` | dialect `htmx` (in `html`, prefixes `hx-`, `data-hx-`) | Requests of `hx-get`, `hx-post`, `hx-put`, `hx-patch`, `hx-delete` with trigger, target and swap |

| Attribute | Result |
|---|---|
| `hx-get`, `hx-post`, `hx-put`, `hx-patch`, `hx-delete` | A request of that method, which replaces the element's own address: a path of the application (`/…`) is an `http` address the element `requests` and a `web` interaction it `offers`; another host's URL is only requested; a relative or empty URL, or one with template syntax, is `unresolved_address` |
| `hx-trigger` | The `event` of the offer: the first event a human causes. Only `load`, `revealed`, `intersect` or `every …`: the element requests and offers nothing. Default as in htmx: `submit` for a form, `change` for `input`, `select`, `textarea`, `click` otherwise |
| `hx-target`, `hx-swap` | The hints `target` and `swap` (its first word) of the offer, inherited from the nearest element that has them |
| `hx-on…` | `script_not_analyzed`: the code is not read |
| Other attributes of htmx 2 | Nothing |
| Anything else with the prefix | `unknown_dialect_attribute`, once per name and document |

For example:

```html
<button hx-get="/owners/1/visits" hx-target="#visits" hx-swap="outerHTML">Show visits</button>
```

is a button that offers `GET /owners/1/visits` on `click`, with the
target `#visits` and the swap `outerHTML`, and requests the `http`
operation `GET /owners/1/visits`.

The dialect has no options.

## Limits

- The code of `hx-on` attributes is not read.
- Thymeleaf's `th:hx-…` attributes (from a Thymeleaf htmx dialect) are
  not read.
- Extensions (`hx-ext`), `hx-boost` and out-of-band swaps do not change
  what is recorded.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
