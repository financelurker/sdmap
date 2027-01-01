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

  test "an Optional runs what it gets for its element, or if it has none" do
    optional = "java.util.Optional"
    given = %{parameters: 1, calls: [], number: nil, class: nil}
    does = &Streams.operator(optional, &1, given)

    for name <- ~w(ifPresentOrElse or orElseGet),
        do: assert(Streams.role(optional, name, "(Ljava/util/function/Supplier;)V") == :operator)

    assert Streams.role(optional, "orElseThrow", "(Ljava/util/function/Supplier;)V") == :operator
    assert Streams.role(optional, "orElseThrow", "()Ljava/lang/Object;") == nil
    assert does.("orElseGet") == {%{"does" => "if_none"}, :keeps}
    assert does.("or") == {%{"does" => "if_none_instead"}, :keeps}
    assert does.("orElseThrow") == {%{"does" => "if_none_instead", "fails" => true}, :keeps}

    assert [{%{"does" => "for_each"}, {:keeps, "optional"}}, {%{"does" => "if_none"}, :ends}] =
             does.("ifPresentOrElse")
  end
end
