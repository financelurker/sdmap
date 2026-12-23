<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Maven reader (`sdmap_maven`)

Reads Maven projects from their POMs, without running Maven, for the
Software Documentation Map plugins.

```elixir
SdmapMaven.Project.load(&File.read(Path.join("shop", &1)),
  profiles: ["prod"],
  repository: &read_from_local_repository/1
)
```

returns the modules of the project, with their coordinates, packaging,
build folder, artifact name, profiles and dependencies, the POMs that were read, and
those that were left out and why.

- Modules are followed from the root POM, also nested ones and those that
  only a profile adds.
- Coordinates, properties, build settings and dependencies are inherited
  from parents in the project and, with the option `repository`, from
  those outside it. A value that only a POM that is missing or the command
  line gives is unknown (`nil`).
- Dependencies get their version and scope from the dependency management,
  imported BOMs included, as in Maven. Test dependencies are left out, and
  version ranges are not resolved.
- What the dependencies need in turn is resolved from the POMs in the
  repository, by Maven's rules (`SdmapMaven.Resolution`), with the licenses
  that the POMs name.
- A profile applies if it is asked for, or if it is active by default and
  no other of its POM is asked for. Conditions such as the JDK are
  reported, never evaluated.
- POMs are untrusted: no entities, no paths out of the project, and limits
  for their number, depth and the length of replaced values.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
