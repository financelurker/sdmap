# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.StreamsTest do
  use ExUnit.Case, async: true

  alias SdmapJar.Streams

  @stream "java.util.stream.Stream"

  defp does(name, given \\ %{}) do
    given = Map.merge(%{parameters: 0, calls: [], number: nil, class: nil}, given)
    @stream |> Streams.operator(name, given) |> elem(0)
  end

  test "streams start and go through operators, collections run one" do
    assert Streams.role("java.util.List", "stream", "()Ljava/util/stream/Stream;") == :start
    assert Streams.role(@stream, "of", "([Ljava/lang/Object;)Ljava/util/stream/Stream;") == :start
    assert Streams.role(@stream, "empty", "()Ljava/util/stream/Stream;") == nil
    assert Streams.role(@stream, "map", "(Ljava/util/function/Function;)V") == :operator
    consumer = "(Ljava/util/function/Consumer;)V"
    assert Streams.role("java.util.List", "forEach", consumer) == :operator
    assert Streams.role("com.x.Mine", "forEach", consumer) == nil
    assert Streams.role("java.util.List", "add", "(Ljava/lang/Object;)Z") == nil
  end

  test "operators say what they do; others keep their name" do
    assert does("limit", %{number: 3}) == %{"does" => "take_first", "limit" => 3}
    assert does("limit") == %{"does" => "take_first"}
    assert does("map", %{number: 3}) == %{"does" => "transform"}
    assert does("sorted") == %{"does" => "sort"}
    assert does("sorted", %{parameters: 1}) == %{"does" => "sort_by"}
    assert does("findFirst") == %{"does" => "take_first"}
    assert does("mapMulti") == %{}
  end
end
