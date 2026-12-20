<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JAR plugin (`sdmap_jar`)

Reads a built Java artifact (JAR, Spring Boot JAR, WAR or EAR) and turns
it into the Java structure of the map. Of an EAR it lists the modules
(`.war`, `.jar`, `.rar` at its top level) and the JARs in `lib/` as
libraries; their code is described by their own maps (see `plugins/map_references`). Nothing in the JAR is executed or loaded; it
is only parsed.

| Plugin | Type | Does |
|---|---|---|
| `SdmapJar.Connector` | connector `jar` | Delivers the file at `options.path` as item `artifact`, with revision `sha256:<digest>` |
| `SdmapJar.Analyzer` | analyzer `jar` | Finds the artifact, bundled libraries, packages, classes, methods, `calls` (ranked by `order`) and `references` |

Example source in a project configuration; the analyzer `jar` starts on
its own when there is a source of type `jar`:

```json
{
  "sources": [
    {"id": "app", "type": "jar", "mode": "pinned", "revision": "sha256:…",
     "options": {"path": "target/app.jar"}}
  ]
}
```

The analyzer accepts the options `max_entries`, `max_entry_size`,
`max_total_size` and `max_ratio`, which tighten or relax the limits that
protect against oversized archives and decompression bombs (see
`SdmapJavaArchive.Zip` in `libs/java_archive`).

Each method with code gets the attribute `control_flow`: its control flow
read from the bytecode, as a graph in the terms of a UML activity (calls,
object creation, reads and writes of fields, decisions with their
conditions where they can be named, loops, exception regions; see the
[data model](../../spec/docs/data-model.md#control-flow)). It makes the map
larger; the option `"control_flow": false` leaves it out.

## Test fixture

`test/fixtures/sample-app/` holds a small Spring-style app, a bundled
library, and `sample-app.jar` built from them. The Spring annotations in
`stubs/` are placeholders with the real names, so no Spring code is needed.
Rebuild or verify the JAR with JDK 21:

```sh
test/fixtures/sample-app/build.sh          # rebuild
test/fixtures/sample-app/build.sh --check  # compare with a fresh build
```

After a change to the analyzer, update the golden file with
`SDMAP_UPDATE_GOLDEN=1 mix test` and review its diff.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
