# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava do
  @moduledoc """
  grpc-java plugin of the Software Documentation Map (SDMap).

    * `SdmapGrpcJava.Analyzer` (type `grpc_java`) builds on the `jar`
      analyzer. It reads the classes that protoc's grpc-java plugin
      generates (`*Grpc`) and maps the Java methods of their stubs and
      service bases to gRPC methods (technology `grpc`); it marks the
      artifact's implementations and calls of these methods, and links
      the services and clients that plain grpc-java code sets up itself.
    * `SdmapGrpcJava.Fallback` (type `grpc_fallback`) runs after the
      analyzers of the frameworks and links each stub call that none of
      them links to its gRPC method in the unknown namespace.

  Frameworks that register services or inject stubs (Spring gRPC,
  grpc-spring) build on what this analyzer records. Nothing is executed;
  class files are only parsed.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapGrpcJava.Analyzer, SdmapGrpcJava.Fallback]
end
