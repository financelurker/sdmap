# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive.HierarchyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmJavaArchive.Hierarchy

  doctest Hierarchy

  defp class(name, opts) do
    %{
      name: name,
      kind: Keyword.get(opts, :kind, "class"),
      access: Keyword.get(opts, :access, ["public"]),
      super: Keyword.get(opts, :super, "java.lang.Object"),
      interfaces: Keyword.get(opts, :interfaces, []),
      methods: Keyword.get(opts, :methods, [])
    }
  end

  defp interface(name, opts), do: class(name, [kind: "interface"] ++ opts)

  defp method(name, access \\ ["public"]), do: %{name: name, descriptor: "()V", access: access}

  defp resolve(classes, class, name),
    do: Hierarchy.resolve(Hierarchy.new(classes), {class, name, "()V"})

  test "finds a method in the class, then in its super classes, nearest first" do
    classes = [
      class("a.Top", methods: [method("m")]),
      class("a.Middle", super: "a.Top", methods: [method("m")]),
      class("a.Bottom", super: "a.Middle")
    ]

    assert resolve(classes, "a.Bottom", "m") == {:ok, {"a.Middle", "m", "()V"}}
    assert resolve(classes, "a.Top", "m") == {:ok, {"a.Top", "m", "()V"}}
    assert resolve(classes, "a.Bottom", "other") == :unresolved
    assert resolve(classes, "x.Unknown", "m") == :unresolved
  end

  test "a super class method wins over a default method" do
    classes = [
      interface("a.Api", methods: [method("m")]),
      class("a.Base", methods: [method("m")]),
      class("a.Impl", super: "a.Base", interfaces: ["a.Api"])
    ]

    assert resolve(classes, "a.Impl", "m") == {:ok, {"a.Base", "m", "()V"}}
  end

  test "finds default methods, the most specific first, also through super classes" do
    classes = [
      interface("a.Hello", methods: [method("hi")]),
      interface("a.Warm", interfaces: ["a.Hello"], methods: [method("hi")]),
      class("a.Base", interfaces: ["a.Warm"]),
      class("a.Impl", super: "a.Base", interfaces: ["a.Hello"])
    ]

    assert resolve(classes, "a.Impl", "hi") == {:ok, {"a.Warm", "hi", "()V"}}
    assert resolve(classes, "a.Warm", "hi") == {:ok, {"a.Warm", "hi", "()V"}}
  end

  test "a default method wins over an abstract one; abstract ones are taken by name" do
    classes = [
      interface("a.Z", methods: [method("m", ["public", "abstract"])]),
      interface("a.Y", methods: [method("m", ["public", "abstract"])]),
      interface("a.D", methods: [method("m")]),
      class("a.Two", interfaces: ["a.Z", "a.Y"]),
      class("a.Three", interfaces: ["a.Z", "a.D"])
    ]

    assert resolve(classes, "a.Two", "m") == {:ok, {"a.Y", "m", "()V"}}
    assert resolve(classes, "a.Three", "m") == {:ok, {"a.D", "m", "()V"}}
  end

  test "skips private and static interface methods" do
    classes = [
      interface("a.Api", methods: [method("p", ["private"]), method("s", ["public", "static"])]),
      class("a.Impl", interfaces: ["a.Api"])
    ]

    assert resolve(classes, "a.Impl", "p") == :unresolved
    assert resolve(classes, "a.Impl", "s") == :unresolved
    assert resolve(classes, "a.Api", "s") == {:ok, {"a.Api", "s", "()V"}}
  end

  test "reports equally specific default methods as ambiguous" do
    classes = [
      interface("a.Left", methods: [method("m")]),
      interface("a.Right", methods: [method("m")]),
      class("a.Both", interfaces: ["a.Right", "a.Left"])
    ]

    assert resolve(classes, "a.Both", "m") ==
             {:ambiguous, [{"a.Left", "m", "()V"}, {"a.Right", "m", "()V"}]}
  end

  test "ends on cycles of malformed bytecode" do
    classes = [
      class("a.A", super: "a.B"),
      class("a.B", super: "a.A", interfaces: ["a.I"]),
      interface("a.I", interfaces: ["a.J"]),
      interface("a.J", interfaces: ["a.I"], methods: [method("m")])
    ]

    assert resolve(classes, "a.A", "m") == {:ok, {"a.J", "m", "()V"}}
    assert resolve(classes, "a.A", "other") == :unresolved
  end

  test "tells which methods may be overridden" do
    hierarchy =
      Hierarchy.new([
        class("a.Open",
          methods: [
            method("m"),
            method("p", ["private"]),
            method("s", ["public", "static"]),
            method("f", ["public", "final"]),
            method("<init>")
          ]
        ),
        class("a.Closed", access: ["public", "final"], methods: [method("m")])
      ])

    assert Hierarchy.overridable?(hierarchy, {"a.Open", "m", "()V"})

    for name <- ~w(p s f <init>),
        do: refute(Hierarchy.overridable?(hierarchy, {"a.Open", name, "()V"}))

    refute Hierarchy.overridable?(hierarchy, {"a.Closed", "m", "()V"})
    refute Hierarchy.overridable?(hierarchy, {"a.Open", "unknown", "()V"})
  end

  property "the result does not depend on the order of the classes" do
    classes = [
      interface("a.Hello", methods: [method("hi")]),
      interface("a.Warm", interfaces: ["a.Hello"], methods: [method("hi")]),
      interface("a.Z", methods: [method("m", ["public", "abstract"])]),
      interface("a.Y", methods: [method("m", ["public", "abstract"])]),
      class("a.Base", interfaces: ["a.Warm", "a.Z"], methods: [method("b")]),
      class("a.Impl", super: "a.Base", interfaces: ["a.Hello", "a.Y"])
    ]

    refs = for c <- ["a.Impl", "a.Base", "a.Warm"], n <- ~w(hi m b x), do: {c, n, "()V"}
    expected = Enum.map(refs, &Hierarchy.resolve(Hierarchy.new(classes), &1))

    check all(keys <- StreamData.list_of(StreamData.integer(), length: length(classes))) do
      shuffled = classes |> Enum.zip(keys) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
      assert Enum.map(refs, &Hierarchy.resolve(Hierarchy.new(shuffled), &1)) == expected
    end
  end
end
