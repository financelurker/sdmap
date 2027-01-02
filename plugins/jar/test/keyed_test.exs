# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.KeyedTest do
  use ExUnit.Case, async: true

  alias SdmapJar.Keyed
  alias SdmapJavaArchive.Hierarchy

  test "an entry of a map of which nothing is known leaves the others" do
    key = %{"constant" => "\"a\""}
    value = %{"parameter" => 0}

    nodes = [
      %{"kind" => "call", "method" => "java.util.Map#entry(", "from" => [key, value]},
      %{
        "kind" => "call",
        "method" => "java.util.Map#ofEntries(",
        "from" => [nil, %{"node" => 0}]
      },
      %{"kind" => "write", "class" => "a.A", "field" => "all", "value" => %{"node" => 1}}
    ]

    made = fn value -> [value] end
    facts = Keyed.facts(nodes, [], "a.A#<init>()V", made, fn _ -> nil end)
    assert {:keyed, {"a.A", "all"}, {key, value}} in facts
  end

  test "the objects by what each says it is for are all only if each class could be read" do
    name = %{name: "name", descriptor: "()V", access: ["public"]}
    class = %{kind: "class", access: [], super: "java.lang.Object", interfaces: [], methods: []}
    port = %{class | kind: "interface"} |> Map.put(:name, "a.Port")
    one = Map.merge(class, %{name: "a.One", interfaces: ["a.Port"], methods: [name]})
    keyed = %{"field" => [{{:by, "a.Port", "name()V"}, nil}]}
    constants = %{"a.One#name()V" => %{"constant" => "\"one\""}}
    known = &Keyed.known(keyed, %{}, constants, Hierarchy.new([port, one], [], &1))

    all = %{"field" => %{%{"constant" => "\"one\""} => {:object, "a.One", :element}}}
    assert known.(nil) == all
    assert known.(:any) == %{}
    # A class that could not be read only counts where it may be below the type.
    assert known.(MapSet.new(["java.lang.Object", "a.Port"])) == %{}
    assert known.(MapSet.new(["java.lang.Object", "lib.Other"])) == all
  end
end
