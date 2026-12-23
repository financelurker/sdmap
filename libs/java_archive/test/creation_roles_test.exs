# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Creation.RolesTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Creation.Roles

  @this %{"this" => true}

  defp call(key, more \\ %{}), do: Map.merge(%{"kind" => "call", "method" => key}, more)

  defp code(nodes, more \\ %{}),
    do: Map.merge(%{"control_flow" => %{"nodes" => nodes, "truncated" => false}}, more)

  defp field(name), do: %{"field" => name, "of" => @this}

  # `withB(b) { return new P(this.a, b); }`, the constructor's arguments
  # being `from`.
  defp copy(from) do
    code(
      [
        %{"kind" => "create", "class" => "P", "method" => "P#<init>(II)V", "from" => from},
        %{"kind" => "return", "value" => %{"one_of" => [@this, %{"node" => 0}]}}
      ],
      %{"parameters" => ["int"]}
    )
  end

  defp methods do
    add = %{"on" => %{"parameter" => 0}}

    %{
      "B#a(I)LB;" => %{"fluent" => %{"name" => "a"}},
      "B#tag(I)LB;" => %{"fluent" => %{"name" => "tags", "adds" => true}},
      "P#setA(I)V" => %{"property" => %{"name" => "a", "access" => "write"}},
      "P#getA()I" => %{"property" => %{"name" => "a", "access" => "read"}},
      "P#<init>(II)V" => %{
        "stores" => [%{"parameter" => 0, "name" => "a"}, %{"parameter" => 1, "name" => "b"}]
      },
      "P#withB(I)LP;" => copy([field("a"), %{"parameter" => 0}]),
      "P#withSwapped(I)LP;" => copy([field("b"), %{"parameter" => 0}]),
      "H#fill(LB;)V" => code([call("B#a(I)LB;", add), call("B#tag(I)LB;", add)]),
      "H#tags(LB;)V" => code([call("B#tag(I)LB;", add), call("B#tag(I)LB;", add)]),
      "H#log(LB;)V" =>
        code([call("B#a(I)LB;", add), call("L#log(LB;)V", %{"from" => [%{"parameter" => 0}]})])
    }
  end

  defp role(node), do: Roles.role(node, &methods()[&1])

  test "a setter, a call that adds an element and the call that builds" do
    assert role(call("B#a(I)LB;")) == {:set, "a"}
    assert role(call("P#setA(I)V")) == {:set, "a"}
    assert role(call("B#tag(I)LB;")) == {:add, "tags"}
    assert role(call("B#build()LP;")) == :build
    assert role(call("P#getA()I")) == nil
    assert role(call("X#unknown()V")) == nil
  end

  test "a constructor that stores each argument in a field of its own" do
    create = %{"kind" => "create", "class" => "P", "method" => "P#<init>(II)V"}
    assert role(Map.put(create, "from", [nil, nil])) == {:fields, ["a", "b"]}
    assert role(Map.put(create, "from", [nil, nil, nil])) == nil
    assert role(create) == nil
  end

  test "a copy with one attribute changed, if the others stay as they are" do
    assert role(call("P#withB(I)LP;")) == {:with, "b"}
    assert role(call("P#withSwapped(I)LP;")) == nil
  end

  test "a routine that only sets attributes of the object it is given" do
    given = %{"from" => [%{"node" => 1}]}
    assert role(call("H#fill(LB;)V", given)) == {:part, 0, ["a", "tags"], false}
    assert role(call("H#tags(LB;)V", given)) == {:part, 0, ["tags"], true}
    assert role(call("H#log(LB;)V", given)) == nil
  end

  test "another technology names the roles of methods that Java gives none" do
    more = fn key -> if key == "M#setName()V", do: {:set, "name"} end
    assert Roles.role(call("M#setName()V"), fn _ -> nil end, more) == {:set, "name"}
    assert Roles.role(call("M#clear()V"), fn _ -> nil end, more) == nil
  end
end
