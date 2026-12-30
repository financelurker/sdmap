# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.KafkaTest do
  use ExUnit.Case, async: true

  alias SdmapSpringConfig.{Kafka, Values}

  defp values(servers) do
    content = "spring.kafka.bootstrap-servers: '#{servers}'"
    Values.read([%{path: "application.yml", entry: "application.yml", content: content}])
  end

  test "a cluster is the sorted host names of its servers" do
    for {servers, cluster} <- [
          {"kafka-2:9092, PLAINTEXT://user@Kafka-1:9092/", "kafka-1,kafka-2"},
          {"[::1]:9092", "::1"},
          {" , ", nil}
        ],
        do: assert({^cluster, []} = Kafka.cluster(values("other"), "default", servers))
  end

  test "it is that of the setting unless a text is given" do
    assert {"kafka", [_ | _]} = Kafka.cluster(values("kafka:9092"), "default")
    assert Kafka.cluster(Values.read([]), "default") == {nil, []}
  end
end
