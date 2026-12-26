# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.TypePatternTest do
  use ExUnit.Case, async: true

  alias SdmapAspectJ.TypePattern

  doctest SdmapAspectJ.TypePattern

  defp m(text, type, types \\ %{}) do
    {:ok, p} = TypePattern.parse(text)
    p |> TypePattern.prepare("a.b") |> TypePattern.match(TypePattern.type(type), &types[&1])
  end

  test "names with * and .." do
    assert m("a..*Service", "a.Service") == :yes
    assert m("a..x..*", "a.b.x.c.D") == :yes
    assert m("*..x..y.*", "a.x.b.x.y.Z") == :yes
    assert m("a..x", "a.b.y") == :no
    assert m("a.*r*ce", "a.OrderService") == :yes
    assert m("*Service", "a.b.OrderService") == :yes
    assert m("*Service", "a.c.OrderService") == :no
    assert m("Str*", "java.lang.String") == :yes
    assert m("*", "a.b.C[]") == :yes
    assert m("a.*", "a.b.C") == :no
  end

  test "nested classes, arrays and type arguments" do
    assert m("a.Outer.Inner", "a.Outer$Inner") == :yes
    assert m("a.Outer$Inner", "a.Outer$Inner") == :yes
    assert m("a.*", "a.Outer$Inner") == :no
    assert m("int[]", "int[]") == :yes
    assert m("int[]", "int[][]") == :no
    assert m("java.util.Map<String, *>", "java.util.Map<java.lang.String, a.X<b.Y, c.Z>>") == :yes
    assert m("java.util.Map<String>", "java.util.Map<java.lang.String, int>") == :no
    assert m("a.Outer.Inner", "a.Outer<b.X>$Inner") == :yes
    assert m("java.util.List<?>", "java.util.List<?>") == :yes
  end

  test "+ takes what is known about super types" do
    types = %{
      "a.C" => %{supertypes: ["a.C", "a.I"]},
      "a.D" => %{supertypes: ["a.D", "lib.X"], complete: false},
      "a.I" => %{supertypes: ["a.I"], subtypes: ["a.C"]}
    }

    assert m("a.I+", "a.C", types) == :yes
    assert m("(a.I || a.J)+", "a.C", types) == :yes
    assert m("a.J+", "a.C", types) == :no
    assert m("lib.Y+", "a.D", types) == :maybe
    assert m("a.I+", "a.D", types) == :no
    assert m("lib.Y+", "lib.Z", types) == :maybe
    assert m("Object+", "int", types) == :no
  end

  test "annotations of the type itself, with values" do
    a = %{"type" => "x.A", "values" => %{"name" => "b", "list" => ["c"]}}

    types = %{
      "a.C" => %{supertypes: ["a.C"], annotations: [a]},
      "a.D" => %{supertypes: ["a.D"], annotations: [Map.put(a, "inherited", true)]}
    }

    assert m("@x.A *", "a.C", types) == :yes
    assert m("@x.A *", "a.D", types) == :no
    assert m("@x.A *", "lib.E", types) == :maybe
    assert m("!@x.A *", "a.C", types) == :no
    assert m("@(x.B || x.A) *", "a.C", types) == :yes
    assert m(~s|@x.A(name = "b") *|, "a.C", types) == :yes
    assert m(~s|@x.A(name != "b") *|, "a.C", types) == :no
    assert m(~s|@x.A(list = "c") *|, "a.C", types) == :maybe
    assert m(~s|@x.A(other = "c") *|, "a.C", types) == :maybe
  end

  test "reports what is wrong" do
    assert TypePattern.parse("a.B<c.D") == {:error, "missing >"}
    assert TypePattern.parse("(a.B") == {:error, "missing )"}
    assert TypePattern.parse("@") == {:error, "expected a type after @"}
    assert TypePattern.parse("a.B c.D") == {:error, "unexpected c.D"}
    assert TypePattern.parse(~s|@A("b *|) == {:error, ~s|missing "|}

    assert TypePattern.parse(String.duplicate("(", 40)) ==
             {:error, "nested deeper than 32 levels"}
  end

  test "many wildcards take no more than linear steps per segment" do
    pattern = String.duplicate("a..", 1000) <> "b"
    type = String.duplicate("a.", 5000) <> "c"
    assert m(pattern, type) == :no
  end
end
