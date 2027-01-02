<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Files and classpath resources (`sdmap_files`)

Turns the files and classpath resources that code reads and writes into
what the map holds, shared by the Software Documentation Map analyzers
`java_io` (the JDK, Apache Commons IO, Guava) and `spring` (Spring's
`Resource`), so that both find the same contract for the same path:

| Function | Does |
|---|---|
| `SdmapFiles.location/2` | Tells a file (`file:`) from a resource in the classpath (`classpath:`, `classpath*:`) and from other locations (`https:`), and reads a location without a prefix as a file or a classpath resource |
| `SdmapFiles.contract/3` | The contract of a file path, as the specification's technology [`file`](../../spec/docs/technologies/file.md) defines it: a fixed file name is the contract, a varying one stands for its folder with the name as a pattern, a listed folder is the folder |
| `SdmapFiles.dataset/4`, `SdmapFiles.trigger/4` | The `dataset` element of such a contract, and the `trigger` element of files arriving there |
| `SdmapFiles.resource_files/2`, `SdmapFiles.resources/3` | The `resource_file` elements that a classpath name, which may hold wildcards, reads |
| `SdmapFiles.Zip` | Lists and reads the entries of a ZIP archive in memory, with limits on entries, sizes and compression ratio; rejects unsafe paths |
| `SdmapFiles.Tar` | Reads the wanted files of a TAR archive in memory, compressed with gzip or not, with limits on entries and sizes; rejects unsafe paths and links |

Everything is a pure function of its arguments; nothing is read or
executed.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
