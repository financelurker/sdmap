<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Maven plugin (`sdmap_maven_analyzer`)

Maps a Maven project from its folder: every module with the artifact it
was built into and what it depends on. POMs are read through [`sdmap_maven`](../../libs/maven/);
Maven never runs, and nothing of the project is executed or loaded.

| Plugin | Type | Does |
|---|---|---|
| `SdmapMavenAnalyzer.Connector` | connector `maven` | Delivers the POMs, with those of parents, BOMs and libraries from the local Maven repository, and, as a part of the source, the built artifact of each module |
| `SdmapMavenAnalyzer.Analyzer` | analyzer `maven` | Says of each artifact which module it is and which profiles it has, links it to its dependencies and these to theirs, names their licenses, and shows the modules that were not built |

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
| `repository` | The local Maven repository (default: `~/.m2/repository`). Only POMs are read from it, never its JARs or `settings.xml` |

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
- **Dependencies** that a module declares or inherits are `depends_on`
  links with their scope, to the artifact of another module, to the
  library the artifact bundles, or else to a library with
  `bundled: false`. Those that only a profile not applied adds name it.
  Test dependencies are left out.
- **What libraries need** in turn is linked in the same way, as Maven
  resolves it for the module: the nearest version, dependency management,
  exclusions and scopes. What another module of the project needs is linked
  at that module.
- **Licenses** of the libraries are named as in their POMs or the parents
  of these.
- **Bundled libraries** whose JAR does not name its Maven coordinates get
  them, and so a purl, if the file name fits exactly one dependency or
  managed dependency of the module. One in another version than the POMs
  give is the warning `other_version`; the map shows the bundled version.

Parents and BOMs outside the project, such as
`spring-boot-starter-parent`, and the POMs of the libraries are copied from
the local repository into the snapshot. Building the project with Maven
puts them there. Missing ones are the warning `missing_pom`; what only they
say, such as versions, is then unknown.

## Limits

- A version range is an unknown version, and what lies behind it is not
  known.
- What a library needs only under a condition, such as a profile for some
  JDK, is not known, because it depends on the machine.
- Outside the project folder only POMs of the local repository are read,
  and no symbolic link is followed. A POM may have at most 4 MiB.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
