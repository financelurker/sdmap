# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaArchive.ImpliedTest do
  # Not async: call counts would include other tests.
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.{Hierarchy, Implied}

  # A class with a method that calls `keys`.
  defp classes(keys) do
    nodes = for key <- keys, do: %{"kind" => "call", "method" => key}

    [
      %{
        name: "a.A",
        kind: "class",
        access: ["public"],
        super: "java.lang.Object",
        interfaces: [],
        fields: [],
        methods: [
          %{
            name: "run",
            descriptor: "()V",
            access: ["public"],
            control_flow: %{"nodes" => nodes, "regions" => []}
          }
        ]
      }
    ]
  end

  test "what a method does is asked once, however often code calls it" do
    asked = fn keys ->
      classes = classes(keys)
      hierarchy = Hierarchy.new(classes)

      {marked, calls} =
        SdmapTest.CallCount.by_function([Implied], fn ->
          Implied.mark(classes, %{}, hierarchy, Hierarchy.overrides(hierarchy))
        end)

      assert marked == classes
      calls[{Implied, :effect, 1}]
    end

    [send, save] = ["b.Mail#send()V", "b.Store#save()V"]
    assert asked.([send]) == 1
    assert asked.(List.duplicate(send, 50) ++ List.duplicate(save, 50)) == 2
  end

  # A class with one method, whose nodes are `nodes`.
  defp class(name, method, descriptor, nodes, more \\ %{}) do
    Map.merge(
      %{
        name: name,
        kind: "class",
        access: ["public"],
        super: "java.lang.Object",
        interfaces: [],
        fields: [],
        methods: [
          %{
            name: method,
            descriptor: descriptor,
            access: ["public"],
            control_flow: %{"nodes" => nodes, "regions" => []}
          }
        ]
      },
      more
    )
  end

  defp implied(nodes, called) do
    classes = [class("a.A", "run", "()V", nodes), called]
    [marked, _] = implied(classes)
    for node <- hd(marked.methods).control_flow["nodes"], do: node["implied"]
  end

  @deletes [%{"kind" => "call", "method" => "java.io.File#delete()Z"}]

  test "a sorted collection made of another one compares its elements" do
    nodes = [
      %{"kind" => "create", "class" => "a.Item", "method" => "a.Item#<init>()V"},
      %{
        "kind" => "call",
        "method" => "java.util.List#of(Ljava/lang/Object;)Ljava/util/List;",
        "from" => [%{"node" => 0}],
        "objects" => [%{"node" => 0}]
      },
      %{
        "kind" => "create",
        "class" => "java.util.TreeSet",
        "method" => "java.util.TreeSet#<init>(Ljava/util/Collection;)V",
        "from" => [%{"node" => 1}]
      }
    ]

    item = class("a.Item", "compareTo", "(La/Item;)I", @deletes)
    assert [nil, nil, [{{"a.Item", "compareTo", _}, false}]] = implied(nodes, item)
  end

  test "Spring's conversion to a class runs the converters to it" do
    convert = fn type ->
      [
        %{
          "kind" => "call",
          "method" =>
            "org.springframework.core.convert.ConversionService#convert" <>
              "(Ljava/lang/Object;Ljava/lang/Class;)Ljava/lang/Object;",
          "cast" => type
        }
      ]
    end

    converter = "org.springframework.core.convert.converter.Converter"
    signature = %{interfaces: [converter <> "<java.lang.String, a.Money>"]}

    reads =
      class("a.Reads", "convert", "(Ljava/lang/String;)La/Money;", @deletes, %{
        interfaces: [converter],
        signature: signature
      })

    assert [[{{"a.Reads", "convert", _}, false}]] = implied(convert.("a.Money"), reads)
    assert [nil] = implied(convert.("a.Other"), reads)
  end

  test "a class overrides toString of a type of a library" do
    to_string = {"x.Login", "toString", "()Ljava/lang/String;"}
    who = class("a.Who", "toString", "()Ljava/lang/String;", @deletes, %{interfaces: ["x.Login"]})
    hierarchy = [who] |> Hierarchy.new(["x.Login"]) |> Hierarchy.inherit([to_string])

    assert [^who] = Implied.mark([who], %{}, hierarchy, Hierarchy.overrides(hierarchy))
  end

  test "a method with an effect that only a library may call is told" do
    back = fn type, annotations ->
      job = class("a.Job", "execute", "()V", @deletes, %{interfaces: [type]})
      job = %{job | methods: Enum.map(job.methods, &Map.put(&1, :annotations, annotations))}
      [marked] = implied([job])
      marked[:called_back]
    end

    assert back.("com.acme.Job", []) == %{
             types: ["com.acme.Job"],
             methods: [{"a.Job", "execute", "()V"}]
           }

    # The JDK and Spring are known; an annotation says who calls the method.
    assert back.("java.lang.Runnable", []) == nil
    assert back.("org.springframework.boot.CommandLineRunner", []) == nil
    assert back.("com.acme.Job", [%{"type" => "com.acme.Listens"}]) == nil
  end

  defp implied(classes) do
    hierarchy = Hierarchy.new(classes)
    Implied.mark(classes, %{}, hierarchy, Hierarchy.overrides(hierarchy))
  end
end
