# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.Kafka do
  @moduledoc """
  The Kafka cluster that a setting names, as the
  [namespace of a topic](../../../../spec/docs/technologies/kafka.md).
  """

  alias SdmapSpringConfig.Values

  @setting "${spring.kafka.bootstrap-servers}"

  @doc """
  The cluster of the bootstrap servers in `text`, by default the setting of
  Spring Boot, for one profile, and the settings that give it. It is `nil` if a
  placeholder has no value.
  """
  @spec cluster(Values.t(), Values.profile(), String.t()) :: {String.t() | nil, [Values.source()]}
  def cluster(values, profile, text \\ @setting) do
    case Values.resolve_profile(values, profile, text) do
      {:ok, servers, sources} -> {hosts(servers), sources}
      {:error, _} -> {nil, []}
    end
  end

  # The host names, sorted, without ports, user info or scheme.
  defp hosts(servers) do
    hosts =
      for server <- String.split(servers, ","),
          server = String.trim(server),
          server != "",
          host = server_host(server),
          host != "",
          uniq: true,
          do: host

    case Enum.sort(hosts) do
      [] -> nil
      sorted -> Enum.join(sorted, ",")
    end
  end

  defp server_host(server) do
    without_scheme = server |> String.split("://", parts: 2) |> List.last()
    hostport = without_scheme |> String.split("@") |> List.last() |> String.split("/") |> hd()

    case Regex.run(~r/\A\[([^\]]*)\]/, hostport) do
      [_, ipv6] -> String.downcase(ipv6)
      nil -> hostport |> String.split(":") |> hd() |> String.downcase()
    end
  end
end
