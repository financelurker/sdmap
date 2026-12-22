<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Maven reader (`sdmap_maven`)

Reads Maven projects from their POMs, without running Maven, for the
Software Documentation Map plugins.

```elixir
SdmapMaven.Project.load(&File.read(Path.join("shop", &1)), profiles: ["prod"])
```

returns the modules of the project, with their coordinates, packaging,
build folder, artifact name and profiles, the POMs that were read, and
those that were left out and why.

- Modules are followed from the root POM, also nested ones and those that
  only a profile adds.
- Coordinates, properties and build settings are inherited from parents in
  the project. Parents outside it are not read yet, so a value that only
  they or the command line give is unknown (`nil`).
- A profile applies if it is asked for, or if it is active by default and
  no other of its POM is asked for. Conditions such as the JDK are
  reported, never evaluated.
- POMs are untrusted: no entities, no paths out of the project, and limits
  for their number, depth and the length of replaced values.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
