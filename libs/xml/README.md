<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# XML reader (`sdmap_xml`)

Reads an XML document of an analyzed artifact, such as `web.xml`, a
Spring bean definition file or JPA's `orm.xml`, into a tree of elements,
with OTP's `xmerl_sax_parser`. It is shared by the Software
Documentation Map analyzers and has no dependencies beyond OTP.

```elixir
{:ok, root} = SdmapXml.parse(~s(<a x="1"><b>hi</b></a>))
SdmapXml.child_text(root, "b")
#=> "hi"
```

## Untrusted input

Analyzed documents are untrusted, so the reader:

- refuses a document type declaration with an internal subset and any
  entity declaration (`{:error, :entity_declaration}`), so that no entity
  is expanded;
- never loads external entities or DTDs, so nothing is read from files
  or the network;
- stops at a depth of 64 and at 100,000 elements (`:too_deep`,
  `:too_many_elements`);
- reports anything it cannot read as `{:error, :malformed}` and never
  raises for a broken document.

It keeps elements (local name and namespace URI), attributes and text;
comments and processing instructions are dropped.

## License

AGPL-3.0-only (see `LICENSES/`).
