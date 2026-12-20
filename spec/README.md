<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# SDMap specification (`sdmap_spec`)

The open, versioned specification of the Software Documentation Map: the map
data model and the map-to-map reference format, with machine-readable schemas.

Status: version 0.1.0, draft and unreleased. Start with [docs/README.md](docs/README.md).

- `priv/schemas/`: JSON Schemas of the map, the snapshot manifest and the
  project configuration
- `examples/`: a valid example of each document
- `docs/`: the specification text
- `lib/`: reference code in Elixir (canonical JSON, identifiers, validation)

## License

- Schemas and reference code: [Apache-2.0](LICENSES/Apache-2.0.txt)
- Specification text: [CC-BY-4.0](LICENSES/CC-BY-4.0.txt)
