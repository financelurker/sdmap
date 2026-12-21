# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.SetupTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Element, Link, Setup}

  doctest SdmapSdk.Setup

  defp example do
    artifact = Element.new("artifact", "s", "app")
    class = Element.new("unit", "s", "p.Client", parent: artifact.id)
    init = Element.new("function", "s", "p.Client#<init>()V", parent: class.id)
    other = Element.new("function", "s", "p.Client#other()V", parent: class.id)

    thing = fn key, kind, methods ->
      %{
        framework: "x",
        key: key,
        name: key,
        kind: kind,
        members: %{"target" => "dns:///a:1", "name" => nil},
        resolved_from: [],
        methods: methods
      }
    end

    %{
      artifact: artifact,
      init: init,
      other: other,
      by_id: Map.new([artifact, class, init, other], &{&1.id, &1}),
      thing: thing
    }
  end

  test "creates the setup of the artifact and the technology, then the things" do
    e = example()
    things = [e.thing.("x channel a", "channel", [e.init])]
    {elements, links} = Setup.things(e.artifact, {"grpc", "gRPC"}, things, e.by_id, [])
    by_key = Map.new(elements, &{&1.key, &1})

    assert Enum.sort(Map.keys(by_key)) == ["setup", "setup grpc", "x channel a"]
    assert by_key["setup"].parent == e.artifact.id
    assert by_key["setup"].attributes == %{"framework" => "sdmap"}
    assert by_key["setup grpc"].parent == by_key["setup"].id
    assert by_key["setup grpc"].name == "gRPC"
    assert by_key["x channel a"].parent == by_key["setup grpc"].id
    assert by_key["x channel a"].layers == ["setup"]

    assert by_key["x channel a"].attributes == %{
             "framework" => "x",
             "setup" => %{"kind" => "channel", "target" => "dns:///a:1"}
           }

    assert links == [Link.new("represents", by_key["x channel a"].id, e.init.id)]
    assert elements == Enum.sort_by(elements, & &1.id)
  end

  test "creates nothing that the map has, and represents no method twice" do
    e = example()

    {first, first_links} =
      Setup.things(
        e.artifact,
        {"grpc", "gRPC"},
        [e.thing.("x a", "channel", [e.init])],
        e.by_id,
        []
      )

    by_id = Map.merge(e.by_id, Map.new(first, &{&1.id, &1}))

    things = [
      e.thing.("y stub", "stub", [e.init, e.other]),
      e.thing.("y other", "stub", [e.other])
    ]

    {elements, links} = Setup.things(e.artifact, {"grpc", "gRPC"}, things, by_id, first_links)

    assert Enum.sort(Enum.map(elements, & &1.key)) == ["y other", "y stub"]
    [stub] = for x <- elements, x.key == "y stub", do: x
    assert links == [Link.new("represents", stub.id, e.other.id)]
  end

  test "no things give nothing" do
    e = example()
    assert Setup.things(e.artifact, {"grpc", "gRPC"}, [], e.by_id, []) == {[], []}
  end
end
