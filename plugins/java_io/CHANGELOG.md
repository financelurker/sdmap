<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_java_io` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `java_queue` finds queues and sinks that Spring injects (`@Bean BlockingQueue<Mail> mails()`).
- `java_jdbc` finds tables whose name comes from the configuration.
- An application and the JARs that only it bundles are analyzed as one, so that nothing
  depends on which class is in which JAR: paths, URLs, topics, SQL and the
  options of commands.
- Texts such as a path, a URL, a statement or a topic that a caller in another JAR of the map gives are found.
- `java_queue` finds the sinks of Reactor (technology `reactor`): what `tryEmitNext` leads to.
- Analyzer `java_http`: the requests of the JDK's own clients (`HttpClient.send` and
  `sendAsync`, `URL.openStream`, `HttpURLConnection`), linked to the service that answers them.
- Analyzer `java_kafka`: the topics that code sends to and listens on with Kafka's own
  clients (`KafkaProducer`, `KafkaConsumer`).
- A note `external_call` names the package of the library as `library`.
- Analyzer `java_queue`: queues of `java.util.concurrent` over which threads hand objects
  to each other are channels, so that an entry leads on to what the other thread does.
- Analyzer `java_external` (`SdmapJavaIo.External`): names at each method the
  calls of libraries whose effects are not known, such as `AmazonS3.deleteObject`, as
  `external_call` in its `diagnostics`.
- The warning `limit_exceeded` names a command whose subcommands are nested too deeply
  to be followed.
- Analyzer `java_jdbc` (`SdmapJavaIo.Jdbc`): the tables that a `Statement` or
  `PreparedStatement` of the JDK reads and writes, at the call that executes it.
  The warning `unresolved_sql` names each call whose SQL or table is not known. The
  tables that match a name known in part (`"delete from " + prefix + "LOCK"`) have
  `runs: possible`, and a table is found if only its schema is not known.
  A statement is followed from where it is prepared through methods, fields, lists
  and lambdas to where it is executed. One that other code gets, as in
  `jdbcTemplate.update(c -> c.prepareStatement(…))`, has `runs: possible`.
- The path of a file access of a branch (`eu ? a : b`),
  a lambda, a method's result, a field, a collection or a call through an
  interface or an inherited method is found as well, not only one that is
  given as a constant or by the callers.
- `shown_in` on the commands of a command line, for viewers.
- Analyzer `java_cli` (`SdmapJavaIo.Cli`): the commands of command line
  programs written with picocli or Spring Shell (2 and 3) are
  `operation`s of the technology `cli`, with their options as `argument`
  contracts that the code running the command `requires`. A command
  whose class inherits `call()` from a base class is exposed by the
  methods of the class that override what it calls, such as `doCall()`,
  so that each command keeps its own code. It reads only what the `jar`
  analyzer adds, so the order of the other analyzers stays.

- Files arriving as triggers: a folder registered with a `WatchService`
  for `ENTRY_CREATE` or `ENTRY_MODIFY`, and a folder that a scheduled
  method (with the `spring` analyzer's schedule trigger) lists, are
  `trigger` contracts of the technology `file`, with heuristic `handles`
  links from the method.

- Resources in the classpath: `Class.getResource`, `getResourceAsStream`
  and `ClassLoader.getResource`, `getResourceAsStream`, `getResources`
  (and `getSystemResource*`), and paths with the prefix `classpath:`, link
  with `reads_resource` to the `resource_file` elements the `spring`
  analyzer found, which now runs first if it runs. A name relative to a
  class is looked up in the calling class's package first. A path with
  `file:` is a file; other schemes are left out.
- A field or getter of a `@ConfigurationProperties` class stands for its
  key, like a `@Value` field: `Files.write(props.getExportDir()…)`.
- A dataset that an earlier analyzer added (`spring`) is linked to, not
  added again.

- File access through Apache Commons IO (`FileUtils`) and Guava
  (`com.google.common.io.Files`), found in the bytecode like the JDK's.

- Analyzer `java_io`: the files and folders that code reads and writes
  through `java.io`, `java.nio.file.Files`, file channels (by their
  `StandardOpenOption`s) and ZIP and JAR archives, as `dataset` contracts of
  the technology `file` (namespace `null`), linked by `reads` and `writes`
  with `heuristic: true` and the source `lines`. Paths are read from the
  bytecode with `SdmapJavaArchive.Addresses`, fields through their `@Value`
  expression, parameters through the callers; placeholders are resolved
  per profile (`resolved_from`). A path without a constant segment gives
  the warning `unresolved_file_path`.

### Changed

- A class file is no longer read again for each field whose text is asked for, unless a constructor
  has `@Value` at a parameter: SQL of large applications is found in half the time.
- Links no longer carry `heuristic` for
  statements, requests, files and options that the code tells.
- Reads and writes of files name the calls that make them (`nodes`).
- The path of a file access has only the names that an object of its type
  can have: in Tomcat, `conf/Tomcat/localhost/web.xml.default`, but not
  `conf/Tomcat/jsp/web.xml.default`, where `jsp` is the name of a servlet.

- Paths that come through more than five methods are found, and names that
  no file has, such as `ROW (24)`, are gone: they came from calls that
  many different methods may answer.
- An argument of a command is named without the word for its kind
  (`verbose` instead of `argument verbose`). Keys, ids, links and the
  attribute `contract` are unchanged.
- A file belongs to the method that decides its path: if a method takes
  the path as a parameter, the link and its line are those of the caller
  that passes it, so that two callers of one helper no longer share their
  files. What the method says itself stays with it.
- Renamed the Mix application `sdm_java_io` to `sdmap_java_io` and its modules from
  `SdmJavaIo` to `SdmapJavaIo`.

### Fixed

- Code that the analyzer fails on leaves out only the control flow of its method, with the
  error `unreadable_code`. It ended the analyzer.
- The lines of a hand-over through a queue, and what belongs to its message, are right also
  behind code that never runs.
- An abstract method in a class that asks a `URLConnection` no longer ends the analysis.
- A write by JDBC says whether the code may roll it back, or an exception undoes it before
  the code commits (`persists`).
- What is put into a queue in the field of another object leads on to the code that takes it.
- Code in a JAR that an application bundles uses the application's configuration files:
  for the paths of files, the topics and cluster of Kafka, and the name of a program.
- Options of a command come from its super classes and mixins at any depth.
- A method that hands a path or an SQL statement on to code that may not use it
  (`if (on) statement.execute(sql);`) has its `reads`, `writes` and
  `reads_resource` as `runs: possible`. Before, they looked sure.
- An artifact without a JAR in the snapshot, such as a Maven module that
  was not built, no longer makes the analyzer report an unreadable JAR.
