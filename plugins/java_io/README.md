<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Java I/O plugin (`sdmap_java_io`)

Finds the files and folders that Java code reads and writes through the
JDK and common libraries, as `dataset` contracts of the technology
[`file`](../../spec/docs/technologies/file.md), and the tables that it reads
and writes through JDBC. It finds the queues over which threads hand objects to
each other, and the topics of code that uses Kafka without a framework. It builds on the `jar`
analyzer and reads the bytecode of the artifact's own classes; the
application's configuration files are read through
[`sdmap_spring_config`](../../libs/spring_config/). Nothing is executed. It
needs no framework, so plain Java programs are covered as well as Spring
applications.

| Plugin | Type | Does |
|---|---|---|
| `SdmapJavaIo.Analyzer` | analyzer `java_io` (requires `jar`) | Links methods to the files and folders they read and write |
| `SdmapJavaIo.Jdbc` | analyzer `java_jdbc` (requires `jar`) | Links methods to the tables that they read and write through plain JDBC, see [JDBC](#jdbc) |
| `SdmapJavaIo.External` | analyzer `java_external` (requires `jar`) | Names the calls of libraries whose effects are not known, see [Other libraries](#other-libraries) |
| `SdmapJavaIo.Http` | analyzer `java_http` (requires `jar`) | Links methods to the operations that they request with the JDK's own HTTP clients, see [HTTP](#http) |
| `SdmapJavaIo.Kafka` | analyzer `java_kafka` (requires `jar`) | Links methods to the topics that they send to and listen on with Kafka's own clients, see [Kafka](#kafka) |
| `SdmapJavaIo.Queues` | analyzer `java_queue` (requires `jar`) | Links the methods that hand objects from one thread to another over a queue, see [Queues](#queues) |
| `SdmapJavaIo.Cli` | analyzer `java_cli` (requires `jar`) | Finds the commands of command line programs and their options, see [Command lines](#command-lines) |

`java_io` applies to an artifact with a method that calls one of these:

| API | Reads | Writes |
|---|---|---|
| `java.io` | `FileInputStream`, `FileReader`, `Scanner(File \| Path)`, `RandomAccessFile`; `File.listFiles`, `File.list` (the folder) | `FileOutputStream`, `FileWriter`, `PrintWriter`, `PrintStream`, `RandomAccessFile` (unless its mode is `"r"`); `File.delete`, `createNewFile`, `renameTo` |
| `java.nio.file.Files` | `readAllBytes`, `readAllLines`, `readString`, `lines`, `newBufferedReader`, `newInputStream`, the source of `copy`; `list`, `walk`, `find`, `newDirectoryStream` (the folder, with its glob) | `write`, `writeString`, `newBufferedWriter`, `newOutputStream`, `createFile`, `delete`, `deleteIfExists`, the target of `copy`, both paths of `move` |
| Channels: `Files.newByteChannel`, `FileChannel.open`, `AsynchronousFileChannel.open` | With `StandardOpenOption.READ`, or without a writing option | With a writing option (`WRITE`, `APPEND`, `CREATE`, `CREATE_NEW`, `TRUNCATE_EXISTING`, `DELETE_ON_CLOSE`) |
| Archives: `java.util.zip.ZipFile`, `java.util.jar.JarFile` | Always | |
| Apache Commons IO: `org.apache.commons.io.FileUtils` | `readFileToString`, `readFileToByteArray`, `readLines`, `lineIterator`, `openInputStream`, the source of `copyFile`, `copyDirectory`, `copyFileToDirectory`; `listFiles`, `iterateFiles` (the folder) | `writeStringToFile`, `writeByteArrayToFile`, `writeLines`, `write`, `openOutputStream`, `touch`, `forceDelete`, `deleteQuietly`, the target of `copyFile`, `copyDirectory`, both of `moveFile`; the target folder of `copyFileToDirectory`, `moveFileToDirectory` |
| Guava: `com.google.common.io.Files` | `readLines`, `asCharSource`, `asByteSource`, `toByteArray`, `newReader`, the source of `copy` | `write` (its file), `asCharSink`, `asByteSink`, `newWriter`, `touch`, a `File` target of `copy`, both of `move` |
| Classpath: `Class`, `ClassLoader` | `Class.getResource`, `getResourceAsStream` (relative to the class's package unless the name starts with `/`); `ClassLoader.getResource`, `getResourceAsStream`, `getResources`, `getSystemResource*` | |

Only an argument whose declared type can name a file (`String`, `File`,
`Path`) is taken as a path, so `new PrintWriter(System.out)` is not a file.
Options of a channel count where the code names them at the call; an
option set built elsewhere is not seen, and the channel then counts as
read.


| Element or link | From |
|---|---|
| `dataset` (technology `file`, namespace `null`) | The canonical path: a file with a fixed name, such as `/var/reports/daily.txt`; for a varying file name, its folder, such as `/out/orders/`, with the file names in `file.patterns` (`{}.csv`); for a listed folder, the folder with the glob of `newDirectoryStream`. `resolved_from` names the configuration values a path was resolved from |
| `reads`, `writes` | The calling method → the dataset, with the source `lines` and the `nodes` of the calls. `runs: possible` where the method hands the path on to code that may not use it, or through an interface (this analyzer does not know the beans that Spring injects). A dataset that the `spring` analyzer already found (through Spring's `Resource`) is linked to, not added again |
| `trigger` (technology `file`), `handles` | A folder that a method registers with a `WatchService` for `ENTRY_CREATE` or `ENTRY_MODIFY`, or that a scheduled method (`@Scheduled`, found by the `spring` analyzer) lists: files arriving there start the method, `heuristic: true` |
| `reads_resource` | The calling method → each `resource_file` of the artifact (found by the `spring` analyzer) that a classpath name reads (`heuristic: true` where a part of the name is computed or the file lies in another package), with the `lines` and `nodes`, and `runs: possible` as above. A relative name is looked up in the package of the calling class first, then in any package; a name may hold wildcards |
| Warning `unresolved_file_path` | A path without any segment free of wildcards, such as one only passed in from outside |

The path is what the code assembles (`SdmapJavaArchive.Addresses`):
constants stay, concatenation, `String.format`, `Path.of`, `Paths.get`,
`Path.resolve`, `new File(parent, child)` and Commons IO's
`FileUtils.getFile` are followed, and a value
computed at run time becomes `{}`. A field stands for its `@Value`
expression (or that of the constructor parameter stored in it), and a
field or getter of a `@ConfigurationProperties` class for its key, such
as `${catalog.export-dir}` for `getExportDir()`; their
placeholders are resolved with the application's configuration (for a JAR
that applications bundle, theirs), one contract per distinct value over the profiles, and stay as written where
they cannot be resolved. A path that a method gets as a parameter is
followed through the code (`SdmapJavaFlow.Texts`). A path with the prefix
`file:` is a file, one with `classpath:` a resource in the classpath, and
one with another scheme (`https:`) is left out. Turning a path into a
contract, and a classpath name into resource files, is shared with the
`spring` analyzer through [`sdmap_files`](../../libs/files/).

An application and the JARs that only it bundles are analyzed as one, by all
analyzers of this plugin: a value from another of these JARs is followed as
one from the same JAR.

Files that one system writes and another one reads meet by their
patterns: the build joins such contracts with `matches` links.

## JDBC

The analyzer `java_jdbc` (`SdmapJavaIo.Jdbc`) applies to an artifact with a
method that prepares or executes a `Statement` or `PreparedStatement` of
`java.sql`.

| Element or link | From |
|---|---|
| `reads`, `writes` | The method → each table that the SQL names, with the `lines` and `nodes` of the call that executes it (`executeQuery`, `executeUpdate`, `execute`, `executeBatch`), not of the one that prepares it. SQL that a caller passes belongs to the caller, `runs: possible` where it hands it on to code that may not execute it, or through an interface. Where one of several statements is executed, each is `runs: possible`. A statement that another method prepares, a field keeps or a caller passes is followed to there. One that other code gets (`jdbcTemplate.update(c -> c.prepareStatement(…))`, a `Map`) and nothing in the map is seen to execute is `runs: possible` where it is prepared. Of a table whose name is known only in part (`"delete from " + prefix + "LOCK"`), each table of the map that matches is `runs: possible`, unless there are more than 20 |
| `dataset` (technology `sql`) | A table that nothing else in the map defines, with `known_from: "sql"` |
| Warning `unresolved_sql` | The code of the map does not say where the statement is prepared; the SQL, or the table in it, is known only at run time, or the name of the table only in part; or a `CallableStatement` calls a routine |
| Warning `ambiguous_table` | Several schemas have a table of the name; the access is left out |

A statement that is prepared but neither executed nor given away, and SQL without
a table, such as `SET SCHEMA`, give nothing.

## Other libraries

The analyzer `java_external` (`SdmapJavaIo.External`) runs after every analyzer
that finds what code reads, writes, requests or publishes. At each method it
names the calls whose effects none of them knows, as the entry `external_call`
of its `diagnostics`:

    lines 254, 259: calls `AmazonS3.doesBucketExistV2`, `AmazonS3.createBucket`
    (com.amazonaws.services.s3); the effects are not known

One text names all calls of a class of the library in the method. `library` names its
package, so that a viewer can name many such calls together. The entry is a
fact about the code, so a build does not report it as a warning.

It leaves out ([`SdmapJavaArchive.Outside`](../../libs/java_archive/)):

- libraries that work on values in memory, such as Jackson or Commons Lang, and logging;
- the technologies that analyzers read, such as JPA, Kafka or Spring Data, also
  where they find nothing;
- calls that only create or close an object, read or set a property, or build up a value;
- the JDK, except calls known to leave the program: `Socket`, `URL`,
  `HttpURLConnection`, `HttpClient`, `ProcessBuilder`, JNDI, RMI, and `ImageIO` with a file.

## Queues

The analyzer `java_queue` (`SdmapJavaIo.Queues`) applies to an artifact with a
method that makes or uses a queue of `java.util.concurrent` (`BlockingQueue`,
`ConcurrentLinkedQueue`, `SynchronousQueue` and so on), and runs after every
analyzer that finds effects.

```java
waiting.put(order);                    // OrderController.place()
while (true) pack(waiting.take());     // Packer.run(), in its own thread
```

| Element or link | From |
|---|---|
| `channel` (technology [`queue`](../../spec/docs/technologies/queue.md)) | A queue that one method fills and another one empties, named after the field that holds it: `OrderController.waiting`. It is followed from `new` through fields, parameters, results and lambdas ([`SdmapJavaFlow.Queues`](../../libs/java_flow/)) |
| `publishes` | The method that puts something in → the queue, with its `lines` and `nodes`; `runs: possible` if it is one of several queues |
| `listens` | The method that works with what is taken → the queue. A method that only returns what it takes stands for its callers. `heuristic: true` if several methods take from the queue, or it is one of several queues. `calls` and `uses` name what may run after the object is taken, if the method does something else before, such as a thread that prepares its work before its loop |
| Note `open_queue` in `diagnostics` | A method where more than eight queues are possible |

No hand-over, and so left out, are a queue that one method fills and empties, a
pool (its objects are taken and put back), and lambdas in a queue: the method
that puts a lambda in already leads to its code. Collections that are not made
for several threads, such as `ArrayDeque`, are not looked at.

A sink of Reactor is found in the same way, as a `channel` of the technology
[`reactor`](../../spec/docs/technologies/reactor.md):

```java
sink.asFlux().map(Order::id).subscribe(this::pack); // listens
sink.tryEmitNext(order);                            // publishes
```

A queue that Spring injects (`@Bean BlockingQueue<Mail> mails()`) is followed from
the `@Bean` method into the fields and parameters it arrives at. Not found yet: what a
`catch` block puts in.

## HTTP

The analyzer `java_http` (`SdmapJavaIo.Http`) applies to an artifact with a
method that uses `java.net.http.HttpClient`, `URL` or `HttpURLConnection`. What
Spring's clients do is found by the [`spring`](../spring/) plugin, with the
same reading of the URL ([`SdmapSpringConfig.Http`](../../libs/spring_config/)).

```java
http.send(HttpRequest.newBuilder(uri).DELETE().build(), handler); // DELETE

var c = (HttpURLConnection) new URL(url).openConnection();
c.setRequestMethod("PUT");
c.getInputStream();                                               // PUT
```

| Element or link | From |
|---|---|
| `operation` (technology [`http`](../../spec/docs/technologies/http.md)), `requests` | The method and path of a request, followed through the code, with its placeholders resolved. A connection sends its request at the first call that asks for the answer |
| Warning `unresolved_url` | A URL without a constant part |

## Kafka

The analyzer `java_kafka` (`SdmapJavaIo.Kafka`) applies to an artifact with a
method that calls a client of Apache Kafka (`KafkaProducer`, `KafkaConsumer` and
their interfaces). What Spring for Apache Kafka does is found by the
[`spring`](../spring/) plugin.

```java
producer.send(new ProducerRecord<>("orders", json));     // publishes orders

consumer.subscribe(List.of("orders"));
while (true)
  for (var record : consumer.poll(second)) store(record); // listens on orders
```

| Element or link | From |
|---|---|
| `channel` (technology [`kafka`](../../spec/docs/technologies/kafka.md)) | A topic, followed through the code, with its placeholders resolved. Its cluster comes from `bootstrap.servers`: what the class names, else the only one that the application names in code or as `spring.kafka.bootstrap-servers`, else it is not known |
| `publishes` | The method that decides the topic of a sent record |
| `listens` | The method that works with what `poll` gives, for each topic that its consumer gets with `subscribe` or `assign`. The consumer is followed from where it is made, or from the field that holds it ([`SdmapJavaFlow.Queues`](../../libs/java_flow/)). `calls` and `uses` name what may run after the poll |
| Warning `unresolved_channel` | A topic without a constant part, a `subscribe` with a pattern, or one with a collection that is made elsewhere |

Not found yet: Kafka Streams.

## Command lines

The command line is an input of a program too. The commands of programs
written with [picocli](https://picocli.info) or Spring Shell are read from
the annotations that the `jar` analyzer found, as the technology
[`cli`](../../spec/docs/technologies/cli.md) describes them, by the
analyzer `java_cli` (`SdmapJavaIo.Cli`). It applies to an artifact with
classes or methods annotated by picocli or Spring Shell, and reads only
what the `jar` analyzer adds, so that the analyzers reading commands
(`spring`, `ui`) run after it.

| Element or link | From |
|---|---|
| `operation` (technology `cli`) | A command: the program's name and the command's words, such as `jbang app install`. picocli: the classes in `subcommands` and the methods annotated with `@Command`, down to those without any; Spring Shell 2: the first `key` of `@ShellMethod`, else the method's name in kebab case; Spring Shell 3: the `command` of `@Command` on the class and the method. Attribute `cli`: `program`, `command`, `options` |
| `config_source` (technology `argument`) | An option, by its longest name without dashes. picocli: `@Option` fields of the class, its superclasses and its `@Mixin` and `@ArgGroup` fields, or `@Option` and `@Mixin` parameters of a command method; Spring Shell: every parameter, by its `@ShellOption` or `@Option` names, else its name |
| `exposes` | The code that runs a command → the command: a command method, the class's own `call()` or `run()`, or, where the class inherits it, the methods of the class that override what the inherited one calls (such as `doCall()`), `heuristic: true` |
| `requires` | The code that runs a command → each of its options |

Both have the application's name (`spring.application.name`) as their
namespace, or none. A picocli program's name is the `name` of its top
command; a Spring Shell program's name is the application's name, else
the artifact's Maven `artifactId`, else its file name without the
version.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
