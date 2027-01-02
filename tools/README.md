<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Repository tools (`sdmap_tools`)

Checks that keep the repository's license and dependency boundaries intact,
which CI runs on every pull request, and a task that finds the projects a
change affects. This project is not published.

Run them from this folder; the optional argument is the repository root and
defaults to `..`.

| Task | Checks |
|---|---|
| `mix sdmap.check.spdx` | Every source file carries the SPDX license identifier of its folder, in a header or in an annotation of `REUSE.toml`. Vendored files may use any license on the allowlist. |
| `mix sdmap.check.deps` | Projects depend on siblings only in the allowed direction, and never through Git or undeclared paths. |
| `mix sdmap.check.neutral` | The code of outputs, `libs/uml`, `libs/reach`, `libs/lifecycle` and the CLI the core holds no names of a technology: package names (`java.util.List`), the names of plugins and of the technologies in the specification (`grpc`), and notations of a language (`<init>`). `priv/neutral.txt` lists what is still there; its numbers may only go down. |
| `mix sdmap.check.appends` | No code appends to the end of a list in a loop (`acc ++ [x]`), which copies the list each time. `priv/appends.txt` lists where the list stays short; its numbers may only go down. |
| `mix sdmap.check.unused` | The product uses every public function of its projects, found from the calls in its compiled modules with Erlang's `xref`; what only tests use counts as unused. `priv/unused.txt` lists what stays and why. Build the product first: `MIX_ENV=prod mix compile` in `cli/`. |
| `mix ex_dna ../{spec,sdk,core,cli,tools}/lib ../libs/*/lib ../plugins/*/lib --max-clones 19` | No new copies of code: [ExDNA](https://hex.pm/packages/ex_dna) finds the groups of equal functions. The number of groups that are still there may only go down, here and in `ci.yml`. |
| `mix sdmap.check.licenses` | Every fetched dependency comes from Hex under an allowed license, every package in a `package-lock.json` (JavaScript test tools) comes from the npm registry under an allowed license, and every vendored file declares an allowed license. Run `mix deps.get` in each project first. |

## Catalogs of constructs

A catalog lists everything that code of a language or technology can hold, and
what SDMap does with each: `{libs,plugins}/*/priv/catalog/*.tsv`. `mix test` of this
project fails if an entry has no decision, if one that the analyzers evaluate has
no test, or if a test names an entry that no catalog has (see
`SdmapTools.Catalog`).

Each line has seven columns, parted by tabs: area, name, kind, decision, stage,
meaning for the map, note. The lines are sorted by area and name, which together
name an entry. The decisions are

| Decision | What SDMap does |
|---|---|
| `evaluate` | From its stage on, the map shows it. Until then, the map says how often the code has it. |
| `none` | Nothing, as it has no effect that the map would show. |
| `display` | Nothing, as it only says how something looks. |
| `type` | Nothing, as nothing of it is left when the code runs. |
| `report` | It is left out on purpose, and the map says how often the code has it. |

`# stage: N` at the top is the stage that the analyzers have reached. Who raises it
adds a test for each entry of that stage:

```elixir
@tag catalog: [{"typescript/syntax", ~w(ClassDeclaration HeritageClause)}]
```

`plugins/js/priv/catalog/typescript.mjs` brings the names in `typescript.tsv` up to new
versions of TypeScript, Angular and RxJS. What is new has no decision yet, so the
test names it.

## Affected projects

`mix sdmap.affected [--base REF] [--run]` lists the projects that the
changes since `REF` (default `origin/main`) can break, and with `--run`
checks each of them the way CI does. See `SdmapTools.Affected` for what
counts as affected.

The folder-to-license mapping, the allowed dependency directions and the
license allowlist live in `SdmapTools.Layout`.
