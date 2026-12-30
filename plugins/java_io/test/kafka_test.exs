# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../libs/spring_config/test/support/bundling.ex", __DIR__)

defmodule SdmapJavaIo.KafkaTest do
  use ExUnit.Case, async: true

  import SdmapJavaIo.TestHelper

  alias SdmapJavaIo.Kafka

  setup_all do
    input = input(%{}, :messaging)
    assert Kafka.applies?(input)
    refute Kafka.applies?(input())
    {:ok, c} = Kafka.analyze(input)
    %{input: input, c: c}
  end

  defp short("io.sdmap.messaging." <> key), do: key |> String.split("(") |> hd()
  defp short(key), do: key

  defp links(input, c, type) do
    keys = Map.new(input.elements ++ c.elements, &{&1.id, short(&1.key)})

    for(l <- c.links, l.type == type, do: {keys[l.from], keys[l.to], l.attributes, keys})
    |> Enum.sort()
  end

  test "a send publishes to the topic of its record, where the topic is decided", context do
    assert [{"PlainKafka$Sender#measured", "kafka meters-1,meters-2 readings", at, _}] =
             links(context.input, context.c, "publishes")

    assert at["runs"] == nil
  end

  test "the method that works with the records listens, with what it does for them", context do
    assert [
             {"PlainKafka$Reader#run", "kafka meters-1,meters-2 readings", run, keys},
             # Nothing says which cluster this consumer reads.
             {"PlainKafka$Replayer#replay", "kafka - history", replay, _}
           ] = links(context.input, context.c, "listens")

    assert [calls] = Map.values(run["calls"])

    # Not `prepare`, which runs once before the first record.
    assert calls |> Enum.map(&keys[&1]) |> Enum.sort() == [
             "PlainKafka$Reader#next",
             "PlainKafka$Reader#store"
           ]

    assert replay == %{}
  end

  test "a topic that comes from outside is a warning", %{c: c} do
    assert [%{code: :unresolved_channel, message: message}] = c.diagnostics
    assert message =~ "PlainKafka$Sender#forward"
  end

  test "a topic that another analyzer found is linked, not added again", %{input: input, c: c} do
    topic = Enum.find(c.elements, &(&1.name == "readings"))
    {:ok, again} = Kafka.analyze(%{input | elements: [topic | input.elements]})
    assert Enum.map(again.elements, & &1.name) == ["history"]
    assert again.links == c.links
  end

  test "options are refused" do
    assert Kafka.validate_options(%{}) == :ok

    assert Kafka.validate_options(%{"a" => 1}) ==
             {:error, [{"/a", "is not an option of the java_kafka analyzer"}]}
  end

  test "a module uses the cluster that the application which bundles it names", %{input: input} do
    # The same as in the code: now only one cluster is known.
    files = %{"application.yml" => "spring.kafka.bootstrap-servers: meters-1,meters-2\n"}
    input = SdmapTest.Bundling.in_applications(input, %{"shop" => files})
    {:ok, c} = Kafka.analyze(input)

    assert [{"PlainKafka$Reader#run", "kafka meters-1,meters-2 readings", _, _}, replay] =
             links(input, c, "listens")

    assert {"PlainKafka$Replayer#replay", "kafka meters-1,meters-2 history", _, _} = replay
  end
end
