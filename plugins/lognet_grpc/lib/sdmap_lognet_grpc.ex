# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLognetGrpc do
  @moduledoc """
  LogNet plugin of the Software Documentation Map (SDMap).

    * `SdmapLognetGrpc.Analyzer` (type `lognet_grpc`) builds on the `jar`
      and `grpc_java` analyzers. It links the gRPC services that LogNet's
      [grpc-spring-boot-starter](https://github.com/LogNet/grpc-spring-boot-starter)
      (`org.lognet`) registers to `operation` contracts of the technology
      `grpc`, in the namespace of the application's Spring configuration.

  LogNet sets up no clients: its users build channels with plain
  grpc-java, which the `grpc_java` analyzer links. Nothing is executed;
  class files are only parsed by the `jar` analyzer, and configuration
  files are only read.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapLognetGrpc.Analyzer]
end
