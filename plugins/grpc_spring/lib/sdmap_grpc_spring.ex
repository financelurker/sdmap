# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcSpring do
  @moduledoc """
  grpc-spring plugin of the Software Documentation Map (SDMap).

    * `SdmapGrpcSpring.Analyzer` (type `grpc_spring`) builds on the `jar`
      and `grpc_java` analyzers. It links the gRPC services that
      [grpc-spring](https://github.com/grpc-ecosystem/grpc-spring)
      (`net.devh`) registers and the stubs it injects to `operation`
      contracts of the technology `grpc`, with namespaces from the
      application's Spring configuration.

  Nothing is executed; class files are only parsed by the `jar` analyzer,
  and configuration files are only read.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapGrpcSpring.Analyzer]
end
