<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Maven plugin (`sdmap_maven_analyzer`)

Maps a Maven project from its folder: every module with the artifact it
was built into. POMs are read through [`sdmap_maven`](../../libs/maven/);
Maven never runs, and nothing of the project is executed or loaded.

| Plugin | Type | Does |
|---|---|---|
| `SdmapMavenAnalyzer.Connector` | connector `maven` | Delivers the POMs and, as a part of the source, the built artifact of each module |
| `SdmapMavenAnalyzer.Analyzer` | analyzer `maven` | Says of each artifact which module it is and which profiles it has, and shows the modules that were not built |

## Configuration

Build the project first, for example with `mvn package`. Then name the
folder of its root `pom.xml`, relative to the configuration file:

```json
{"sources": [{"id": "shop", "type": "maven", "mode": "refreshed", "options": {"path": "."}}]}
```

| Option | Meaning |
|---|---|
| `path` | The folder of the root POM (required) |
| `profiles` | The Maven profiles the project was built with, as in `mvn -P`. Those active by default need not be named |

## What it finds

Each module that builds an artifact (every packaging but `pom`) becomes
the source `<source>/<artifactId>`, such as `shop/shop-core`. If two
modules share an `artifactId`, a digest of the module's path follows it.

- **Built modules** have the type `jar`, so all Java analyzers read them
  like a configured JAR. The artifact is the file in the module's build
  folder with its `finalName`, or else the only one whose
  `pom.properties` name the module. Several such files are a warning, and
  none is read.
- **Modules that are not built** are shown with their coordinates but
  without code, and with the warning `module_not_built`.
- **Profiles** are in the attribute `maven` of each artifact (see the
  [data model](../../spec/docs/data-model.md#attributes-of-maven-modules)):
  which there are, what activates and what they change, and which the map
  applies. A module that only a profile not applied adds is shown and
  marked; it is no warning if it is not built.

## Limits

- Parents outside the project, such as `spring-boot-starter-parent`, are
  not read yet. A build folder or `finalName` that only they set is not
  known.
- Dependencies are not read from the POMs yet.
- Nothing outside the project folder is read, and no symbolic link is
  followed. A POM may have at most 4 MiB.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
