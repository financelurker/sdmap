<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Java I/O plugin (`sdm_java_io`)

Finds the files and folders that Java code reads and writes through the
JDK and common libraries, as `dataset` contracts of the technology
[`file`](../../spec/docs/technologies/file.md). It builds on the `jar`
analyzer and reads the bytecode of the artifact's own classes; the
application's configuration files are read through
[`sdm_spring_config`](../../libs/spring_config/). Nothing is executed. It
needs no framework, so plain Java programs are covered as well as Spring
applications.

| Plugin | Type | Does |
|---|---|---|
| `SdmJavaIo.Analyzer` | analyzer `java_io` (requires `jar`) | Links methods to the files and folders they read and write |

It applies to an artifact with a method that calls one of these:

| API | Reads | Writes |
|---|---|---|
| `java.io` | `FileInputStream`, `FileReader`, `Scanner(File \| Path)`, `RandomAccessFile`; `File.listFiles`, `File.list` (the folder) | `FileOutputStream`, `FileWriter`, `PrintWriter`, `PrintStream`, `RandomAccessFile` (unless its mode is `"r"`); `File.delete`, `createNewFile`, `renameTo` |
| `java.nio.file.Files` | `readAllBytes`, `readAllLines`, `readString`, `lines`, `newBufferedReader`, `newInputStream`, the source of `copy`; `list`, `walk`, `find`, `newDirectoryStream` (the folder, with its glob) | `write`, `writeString`, `newBufferedWriter`, `newOutputStream`, `createFile`, `delete`, `deleteIfExists`, the target of `copy`, both paths of `move` |
| Channels: `Files.newByteChannel`, `FileChannel.open`, `AsynchronousFileChannel.open` | With `StandardOpenOption.READ`, or without a writing option | With a writing option (`WRITE`, `APPEND`, `CREATE`, `CREATE_NEW`, `TRUNCATE_EXISTING`, `DELETE_ON_CLOSE`) |
| Archives: `java.util.zip.ZipFile`, `java.util.jar.JarFile` | Always | |
| Apache Commons IO: `org.apache.commons.io.FileUtils` | `readFileToString`, `readFileToByteArray`, `readLines`, `lineIterator`, `openInputStream`, the source of `copyFile`, `copyDirectory`, `copyFileToDirectory`; `listFiles`, `iterateFiles` (the folder) | `writeStringToFile`, `writeByteArrayToFile`, `writeLines`, `write`, `openOutputStream`, `touch`, `forceDelete`, `deleteQuietly`, the target of `copyFile`, `copyDirectory`, both of `moveFile`; the target folder of `copyFileToDirectory`, `moveFileToDirectory` |
| Guava: `com.google.common.io.Files` | `readLines`, `asCharSource`, `asByteSource`, `toByteArray`, `newReader`, the source of `copy` | `write` (its file), `asCharSink`, `asByteSink`, `newWriter`, `touch`, a `File` target of `copy`, both of `move` |

Only an argument whose declared type can name a file (`String`, `File`,
`Path`) is taken as a path, so `new PrintWriter(System.out)` is not a file.
Options of a channel count where the code names them at the call; an
option set built elsewhere is not seen, and the channel then counts as
read.

| Element or link | From |
|---|---|
| `dataset` (technology `file`, namespace `null`) | The canonical path: a file with a fixed name, such as `/var/reports/daily.txt`; for a varying file name, its folder, such as `/out/orders/`, with the file names in `file.patterns` (`{}.csv`); for a listed folder, the folder with the glob of `newDirectoryStream`. `resolved_from` names the configuration values a path was resolved from |
| `reads`, `writes` | The calling method → the dataset, `heuristic: true`, with the source `lines` of the calls |
| Warning `unresolved_file_path` | A path without any segment free of wildcards, such as one only passed in from outside |

The path is what the code assembles (`SdmJavaArchive.Addresses`):
constants stay, concatenation, `String.format`, `Path.of`, `Paths.get`,
`Path.resolve`, `new File(parent, child)` and Commons IO's
`FileUtils.getFile` are followed, and a value
computed at run time becomes `{}`. A field stands for its `@Value`
expression (or that of the constructor parameter stored in it); its
placeholders are resolved with the application's configuration, one
contract per distinct value over the profiles, and stay as written where
they cannot be resolved. A path that a method gets as a parameter is
looked up in its callers, up to three levels.

Files that one system writes and another one reads meet by their
patterns: the build joins such contracts with `matches` links.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
