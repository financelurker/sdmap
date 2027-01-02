<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# npm plugin (`sdmap_npm`)

Maps a JavaScript or TypeScript project, such as an Angular workspace, from
its sources: every application and library, and the packages that it needs.
Neither npm nor a build runs, and nothing of the project is executed.

| Plugin | Type | Does |
|---|---|---|
| `SdmapNpm.Connector` | connector `npm` | Delivers the files that say how the project is built and, as a part of the source, the code of each application and library |
| `SdmapNpm.Analyzer` | analyzer `npm` | Gives each of them an artifact, says how it is built, and links it to its packages and these to theirs |

## Configuration

Name the folder of the root `package.json`, relative to the configuration
file. The project needs neither to be built nor installed:

```json
{"sources": [{"id": "shop", "type": "npm", "mode": "refreshed", "options": {"path": "."}}]}
```

| Option | Meaning |
|---|---|
| `path` | The folder of the root `package.json` (required) |
| `configuration` | The configuration of the build that the map describes, as in `ng build --configuration`. By default the one that the build takes by itself |

## What it finds

- **Applications and libraries** of `angular.json`, of Nx (`project.json`,
  or `workspace.json` of older versions) and of workspaces of npm, yarn and
  pnpm. Each becomes the source `<source>/<name>`, such as `shop/web`. A
  name with other characters than a source may have, such as `@shop/ui`,
  gets a digest. Several projects share an artifact for the workspace, which
  holds their packages, each once. A folder without any of these files is one project.
- **How it is built**: the configuration, the files where the build starts
  and those that it replaces, such as `environment.ts` (see the
  [data model](../../spec/docs/data-model.md#attributes-of-npm-projects)).
- **Packages** in the exact versions of the lock file: `package-lock.json`
  (versions 1 to 3), `yarn.lock` (yarn 1 and later) and `pnpm-lock.yaml`
  (pnpm 7 to 9). Those that only development needs are marked. npm names
  the licenses in its lock file from version 2 on; yarn and pnpm do not.
- **The result of a build**: a folder without a `package.json` is searched
  for source maps that hold the code. Its packages are then unknown.

## Limits

- An application without a target `build`, such as one that only runs
  end-to-end tests, is left out with a warning.
- If several projects share one `package.json`, it does not say which of
  them needs which package: the warning `shared_packages`.
- Changes of `yarn.lock` by `resolutions` with patterns are not followed.
- A file may have at most 16 MiB, a lock file or source map 128 MiB.
- The code itself is delivered, but not analyzed yet.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
