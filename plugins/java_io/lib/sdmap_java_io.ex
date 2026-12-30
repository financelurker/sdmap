# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo do
  @moduledoc """
  Java I/O plugin of the Software Documentation Map (SDMap).

    * `SdmapJavaIo.Analyzer` (type `java_io`) builds on the `jar` analyzer
      and finds the files and folders that the code reads and writes
      through `java.io` and `java.nio.file.Files`, as `dataset` contracts
      of the technology `file`.
    * `SdmapJavaIo.Jdbc` (type `java_jdbc`) builds on the `jar` analyzer
      and finds the tables that the code reads and writes through the
      JDK's JDBC, as `dataset` contracts of the technology `sql`.
    * `SdmapJavaIo.External` (type `java_external`) builds on the `jar`
      analyzer and names the calls of libraries whose effects are not known.
    * `SdmapJavaIo.Cli` (type `java_cli`) builds on the `jar` analyzer
      and finds the commands of command line programs written with
      picocli or Spring Shell, with their options, as `operation`s of the
      technology `cli`.
    * `SdmapJavaIo.Kafka` (type `java_kafka`) builds on the `jar` analyzer
      and finds the topics that code sends to and listens on with Kafka's own
      clients, as `channel`s of the technology `kafka`.
    * `SdmapJavaIo.Http` (type `java_http`) builds on the `jar` analyzer and finds
      the requests that code makes with the HTTP clients of the JDK, as
      `operation`s of the technology `http`.
    * `SdmapJavaIo.Queues` (type `java_queue`) builds on the `jar` analyzer
      and finds the queues of `java.util.concurrent` over which threads hand
      objects to each other, as `channel`s of the technology `queue`.

  It reads the bytecode and only parses it; nothing is executed. It needs
  no framework: plain Java programs are covered as well as Spring
  applications.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins,
    do: [
      SdmapJavaIo.Analyzer,
      SdmapJavaIo.Cli,
      SdmapJavaIo.External,
      SdmapJavaIo.Http,
      SdmapJavaIo.Jdbc,
      SdmapJavaIo.Kafka,
      SdmapJavaIo.Queues
    ]
end
