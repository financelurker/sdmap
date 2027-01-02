<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# YAML reader (`sdmap_yaml`)

A tolerant reader of the block mappings of YAML files, shared by Software
Documentation Map plugins. It has no runtime dependencies.

```elixir
SdmapYaml.entries("server:\n  port: 8080\n")
#=> {[%{path: ["server", "port"], value: "8080", document: 0}], []}
```

It gives the keys with the keys around them and the scalar values that
stand on the line of their key. Sequences, flow collections (`[…]`,
`{…}`), block scalars and aliases are entries without a value. What it does
not follow, such as merge keys and complex keys, it reports with the number
of the line and skips.

The input is untrusted: nothing is resolved or evaluated, nesting is limited
to 64 levels, and the reader never raises. Its work grows linearly with the
number of lines.

What a key means belongs to the caller:
[`sdmap_spring_config`](../spring_config/) joins nested keys with dots, as
Spring does.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
