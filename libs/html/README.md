<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# HTML parser (`sdmap_html`)

A tolerant, deterministic HTML parser, shared by the Software
Documentation Map analyzers of user interfaces (the `html` analyzer and
its dialects, such as Thymeleaf). It reads HTML documents and templates
into a simplified tree with line, column and byte offset for every node
and attribute, and reports broken markup as diagnostics. It has no
runtime dependencies.

```elixir
{:ok, doc} = SdmapHtml.parse(~s(<form action="/owners/new" method=post><input name=lastName required></form>))
[form] = SdmapHtml.Tree.elements(doc, "form")
SdmapHtml.Tree.attribute(form, "action")
#=> "/owners/new"
```

## What it does

- **Tokenizer** following the WHATWG HTML standard: tags and attributes,
  comments, DOCTYPE, raw text (`script`, `style`, `textarea`, `title` and
  others, including the escapes of script data), CDATA in SVG and MathML,
  named character references (the full table, longest match, legacy names
  without `;`) and numeric ones.
- **Simplified tree** (`SdmapHtml.Document`): elements, text, comments and
  DOCTYPEs. Void elements, raw text elements, implied end tags (`p`,
  `li`, `dt`/`dd`, `option`/`optgroup`, table sections, rows and cells,
  ruby) and the scopes of end tags follow the standard. Each node has an
  `id`, its index in document order, by which other code refers to it.
- **Positions**: line and column (from 1, in code points) and the byte
  offset in the original file for every node and attribute; for an
  attribute also the bytes of its raw value (without quotes, before
  character references are decoded), and for text its bytes in the file.
  These are what the map's `embedded_code` entries need.
- **Encoding detection**: byte order mark, an encoding from the caller
  (such as a `Content-Type` header), `<meta charset>` in the first 1024
  bytes, else UTF-8. Supported: UTF-8, windows-1252 (also for Latin-1 and
  ASCII), ISO-8859-15, UTF-16LE and UTF-16BE.

## On purpose unlike a browser

The tree stays close to the source, because analyzers read templates and
fragments, not rendered pages:

- no implied `html`, `head`, `body` or `tbody` is added;
- nothing is moved: no adoption agency for misnested formatting elements,
  no foster parenting in tables;
- `noscript` is read as markup (scripting disabled);
- names of SVG and MathML elements and attributes stay in lower case.

As browsers do, a `<form>` inside a form, and a second `html`, `head` or
`body` inside one, are ignored.

## Untrusted input

The parser only parses: nothing in a document is executed or loaded. It
never raises on its input; whatever is broken is a diagnostic, and
parsing goes on. Limits keep hostile input in check:

| Option | Default | Past the limit |
|---|---|---|
| `max_bytes` | 8 MiB | the input is refused (`{:error, %{code: :input_too_large}}`) |
| `max_depth` | 512 | deeper elements are added flat (`depth_limit_exceeded`) |
| `max_attributes` | 256 per element | further attributes are dropped (`attribute_limit_exceeded`) |
| `max_nodes` | 500,000 | the rest of the document is left out (`node_limit_exceeded`) |
| `max_character_references` | 200,000 | further references stay as written (`character_reference_limit_exceeded`) |
| `max_diagnostics` | 1,000 | further ones are counted in one `too_many_diagnostics` |

Diagnostics carry a code, a line and a column, and at most a tag or
attribute name or an encoding label (cut to 64 bytes), never text or
attribute values. Codes of the tokenizer are the parse errors of the
standard in snake case; the others are `unclosed_element`,
`unexpected_end_tag`, `unexpected_start_tag`,
`unexpected_html_element_in_foreign_content`,
`non_void_html_element_start_tag_with_trailing_solidus`,
`unsupported_encoding`, `invalid_byte_sequence` and the limits above.

The parser is a pure function: the same bytes and options give the same
tree on every machine.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt). The table of named character
references in `vendor/entities/` comes from the npm package
[`entities`](https://github.com/fb55/entities) 3.0.1 by Felix Böhm, under
[BSD-2-Clause](LICENSES/BSD-2-Clause.txt) (see
`vendor/entities/LICENSE`).
