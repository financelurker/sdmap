<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Source code of an artifact (`sdmap_source`)

What source code adds to the functions of a compiled artifact, shared by
the Software Documentation Map plugins that analyze artifacts: names of
parameters, types and descriptions, and where the two differ.

| Function | Does |
|---|---|
| `SdmapSource.compare/3` | Finds the source code of each function of a file by kind, name and number of parameters, and says where source code and artifact differ |
| `SdmapSource.at_line/2` | Chooses among several definitions of a function, one for each case of a condition, the one that was compiled |

The artifact says what runs, the source code what it is called and what it
means. So the source code never adds a function to the map. SDMap takes for
granted that the two belong together; each difference is a
`t:SdmapSource.deviation/0`:

| Change | Meaning |
|---|---|
| `:moved` | The function begins at another line |
| `:not_in_source` | The artifact has a function that the source code has not, and no code that may have written it, such as the use of a macro, is at its line |
| `:not_in_artifact` | The source code has an exported function, under no condition, that the artifact has not |

The library knows no language: an analyzer reads its language into
`t:SdmapSource.code/0`, as [`sdmap_beam`](../beam/) does for Elixir and
Erlang.

Everything is a pure function of its arguments, and its work grows linearly
with them.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
