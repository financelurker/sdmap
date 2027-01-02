# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.HierarchyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJavaArchive.Hierarchy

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

  test "objects/2 gives the classes that may have objects of a type" do
    classes = [
      interface("Top", []),
      interface("Sub", interfaces: ["Top"]),
      class("Base", access: ["public", "abstract"], interfaces: ["Sub"]),
      class("B", super: "Base"),
      class("A", interfaces: ["Top"]),
      class("Other", [])
    ]

    hierarchy = Hierarchy.new(classes)
    assert Hierarchy.objects(hierarchy, ["Top", "Sub"]) == %{"Top" => ["A", "B"], "Sub" => ["B"]}
    assert Hierarchy.objects(hierarchy, []) == %{}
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

  defp overrides(classes) do
    for {{fc, fm, _}, {tc, tm, _}, via, _kind} <- Hierarchy.overrides(Hierarchy.new(classes)),
        do: {"#{fc}.#{fm}", "#{tc}.#{tm}", via}
  end

  test "links each method to the nearest methods it overrides or implements" do
    classes = [
      interface("a.Api", methods: [method("m", ["public", "abstract"])]),
      interface("a.Sub", interfaces: ["a.Api"], methods: [method("m")]),
      class("a.Top", methods: [method("m"), method("<init>")]),
      class("a.Middle", super: "a.Top"),
      class("a.Bottom",
        super: "a.Middle",
        interfaces: ["a.Sub"],
        methods: [method("m"), method("<init>")]
      )
    ]

    assert overrides(classes) == [
             {"a.Bottom.m", "a.Sub.m", []},
             {"a.Bottom.m", "a.Top.m", []},
             {"a.Sub.m", "a.Api.m", []}
           ]
  end

  test "a method implements a method without code and overrides one with code" do
    classes = [
      interface("a.Api", methods: [method("m", ["public", "abstract"]), method("d")]),
      class("a.Abstract",
        access: ["public", "abstract"],
        methods: [method("a", ["public", "abstract"])]
      ),
      class("a.Base", methods: [method("c")]),
      class("a.Impl",
        super: "a.Base",
        interfaces: ["a.Api"],
        methods: [method("m"), method("d"), method("c")]
      ),
      class("a.Concrete", super: "a.Abstract", methods: [method("a")])
    ]

    kinds =
      for {{fc, fm, _}, {tc, tm, _}, _via, kind} <- Hierarchy.overrides(Hierarchy.new(classes)),
          do: {"#{fc}.#{fm}", "#{tc}.#{tm}", kind}

    assert kinds == [
             {"a.Concrete.a", "a.Abstract.a", :implements},
             {"a.Impl.c", "a.Base.c", :overrides},
             # A default method has code.
             {"a.Impl.d", "a.Api.d", :overrides},
             {"a.Impl.m", "a.Api.m", :implements}
           ]
  end

  test "private, static and package-private methods of other packages are not overridden" do
    classes = [
      class("a.Base",
        methods: [
          method("p", ["private"]),
          method("s", ["public", "static"]),
          method("pkg", []),
          method("near", [])
        ]
      ),
      class("b.Sub",
        super: "a.Base",
        methods: [method("p"), method("s", ["public", "static"]), method("pkg")]
      ),
      class("a.Same", super: "a.Base", methods: [method("near"), method("q", ["private"])])
    ]

    assert overrides(classes) == [{"a.Same.near", "a.Base.near", []}]
  end

  test "an inherited method implements an interface via the class that introduces it" do
    classes = [
      interface("a.Labeled", methods: [method("label", ["public", "abstract"])]),
      class("a.LabelBase", methods: [method("label")]),
      class("a.Product", super: "a.LabelBase", interfaces: ["a.Labeled"]),
      class("a.Special", super: "a.Product"),
      class("a.Item", super: "a.LabelBase", interfaces: ["a.Labeled"]),
      # Implements it itself: no via.
      class("a.Own", super: "a.LabelBase", interfaces: ["a.Labeled"], methods: [method("label")])
    ]

    assert overrides(classes) == [
             {"a.LabelBase.label", "a.Labeled.label", ["a.Item", "a.Product"]},
             {"a.Own.label", "a.LabelBase.label", []},
             {"a.Own.label", "a.Labeled.label", []}
           ]
  end

  test "overrides end on cycles of malformed bytecode" do
    classes = [
      class("a.A", super: "a.B", interfaces: ["a.I"], methods: [method("m")]),
      class("a.B", super: "a.A", methods: [method("m")]),
      interface("a.I", interfaces: ["a.I"], methods: [method("m")])
    ]

    assert overrides(classes) == [
             {"a.A.m", "a.B.m", []},
             {"a.A.m", "a.I.m", []},
             {"a.B.m", "a.A.m", []},
             {"a.B.m", "a.I.m", []}
           ]
  end

  test "a method that a library type may declare is inherited" do
    classes = [
      interface("a.MyConsumer", interfaces: ["java.util.function.Consumer"]),
      class("a.Impl", interfaces: ["a.MyConsumer"], methods: [method("accept")]),
      class("a.Words", super: "java.util.AbstractList", interfaces: ["a.Sized", "x.Lib"]),
      interface("a.Sized", interfaces: ["x.Other"]),
      class("a.Letters", super: "a.Words", methods: [method("get")]),
      class("a.Plain", [])
    ]

    hierarchy = Hierarchy.new(classes)

    # Through an interface of a library: implemented.
    accept = {"a.MyConsumer", "accept", "()V"}
    assert Hierarchy.resolve(hierarchy, accept) == {:inherited, accept}

    assert Hierarchy.library_types(hierarchy, accept) ==
             {:implements, ["java.util.function.Consumer"]}

    assert Hierarchy.resolve(hierarchy, {"a.Impl", "accept", "()V"}) ==
             {:ok, {"a.Impl", "accept", "()V"}}

    # Through a super class of a library first, then its interfaces, also
    # those of known interfaces: overridden.
    get = {"a.Letters", "size", "()V"}
    assert Hierarchy.resolve(hierarchy, get) == {:inherited, get}

    assert Hierarchy.library_types(hierarchy, get) ==
             {:overrides, ["java.util.AbstractList", "x.Lib", "x.Other"]}

    # Methods of java.lang.Object that may be overridden, but not final ones.
    to_string = {"a.Plain", "toString", "()Ljava/lang/String;"}
    assert Hierarchy.resolve(hierarchy, to_string) == {:inherited, to_string}
    assert Hierarchy.library_types(hierarchy, to_string) == {:overrides, ["java.lang.Object"]}

    assert Hierarchy.resolve(hierarchy, {"a.Plain", "getClass", "()Ljava/lang/Class;"}) ==
             :unresolved

    assert Hierarchy.resolve(hierarchy, {"a.Plain", "other", "()V"}) == :unresolved

    # A JDK type itself, and a known method, are not inherited.
    assert Hierarchy.resolve(hierarchy, {"java.lang.Runnable", "run", "()V"}) == :unresolved
    assert Hierarchy.library_types(hierarchy, {"a.Impl", "accept", "()V"}) == nil
  end

  describe "handed/3" do
    defp handed(classes, class, as, inherited \\ []) do
      classes |> Hierarchy.new() |> Hierarchy.inherit(inherited) |> Hierarchy.handed(class, as)
    end

    test "gives the methods that may implement a method of a library type" do
      classes = [
        interface("a.Api", methods: [method("list", ["public", "abstract"])]),
        class("a.Base", methods: [method("close"), method("hidden", ["private"])]),
        class("a.Task",
          super: "a.Base",
          interfaces: ["a.Api", "java.lang.Runnable"],
          methods: [
            method("run"),
            method("list"),
            method("step", ["protected"]),
            method("local", []),
            method("make", ["public", "static"]),
            %{name: "toString", descriptor: "()Ljava/lang/String;", access: ["public"]},
            method("<init>")
          ]
        )
      ]

      # `list` implements a method of the application, and `Runnable` declares
      # only `run`.
      run = [{"a.Task", "run", "()V"}]
      assert handed(classes, "a.Task", "x.Lib") == run

      # With a type that nothing is known of, `close` may come from the library as well:
      # the hierarchy cannot tell. `step` cannot, as an interface declares no protected method.
      all = [{"a.Base", "close", "()V"} | run]
      [api, base, task] = classes
      unknown = [api, base, %{task | interfaces: ["x.Job" | task.interfaces]}]
      assert handed(unknown, "a.Task", "x.Lib") == all

      extended = [api, %{base | super: "x.Base"}, task]
      assert handed(extended, "a.Task", "x.Lib") == all ++ [{"a.Task", "step", "()V"}]

      # What Runnable declares is known. A class without it inherits it from
      # a library, which may call what the class has instead.
      assert handed(unknown, "a.Task", "java.lang.Runnable") == run
      assert handed(unknown, "a.Task", "java.util.concurrent.Callable") == all

      hierarchy = Hierarchy.new(classes)
      assert Hierarchy.protected?(hierarchy, {"a.Task", "step", "()V"})
      refute Hierarchy.protected?(hierarchy, {"a.Task", "run", "()V"})
      refute Hierarchy.protected?(hierarchy, {"x.Lib", "run", "()V"})
    end

    test "gives what the library types above declare, and what reflection may find" do
      classes = [
        class("a.Task",
          super: "x.Base",
          interfaces: ["java.io.Serializable"],
          methods: [
            method("run"),
            method("stop"),
            %{method("stop") | descriptor: "(I)V"},
            method("extra"),
            method("getName"),
            method("getaway"),
            method("writeReplace"),
            Map.put(method("hook"), :annotations, [%{"type" => "x.Hook"}]),
            Map.put(method("old"), :annotations, [%{"type" => "java.lang.Deprecated"}]),
            Map.put(method("gone"), :annotations, [%{"type" => "jakarta.persistence.PostRemove"}])
          ]
        )
      ]

      base = %{above: ["java.lang.Object", "x.Job"], methods: MapSet.new([{"stop", 1}])}
      job = %{above: [], methods: MapSet.new([{"run", 0}])}
      libraries = %{"x.Base" => base, "x.Job" => job}

      names = fn libraries ->
        hierarchy = Hierarchy.new(classes, ["x.Base"], nil, libraries)
        call = {"x.Base", "start", "()V"}

        for hierarchy <- [hierarchy, Hierarchy.inherit(hierarchy, [call])],
            uniq: true,
            do: for({_, name, d} <- Hierarchy.handed(hierarchy, "a.Task", "x.Job"), do: name <> d)
      end

      assert names.(libraries) == [
               ["getName()V", "hook()V", "run()V", "stop(I)V", "writeReplace()V"]
             ]

      # If one of them could not be read, each method may be one of its.
      assert [all] = names.(Map.delete(libraries, "x.Job"))
      assert length(all) == 10
    end

    test "gives none for an object handed over as Object or as a known type" do
      classes = [
        interface("a.Api", []),
        class("a.Task", interfaces: ["a.Api", "java.lang.Runnable"], methods: [method("run")])
      ]

      assert handed(classes, "a.Task", "java.lang.Object") == []
      assert handed(classes, "a.Task", "a.Api") == []
      assert handed(classes, "a.Api", "java.lang.Runnable") == []
      assert handed(classes, "a.Unknown", "java.lang.Runnable") == []
    end

    test "gives none for a class without a library type above it" do
      classes = [
        interface("a.Api", methods: [method("run", ["public", "abstract"])]),
        class("a.Task", interfaces: ["a.Api"], methods: [method("run"), method("other")])
      ]

      assert handed(classes, "a.Task", "java.lang.Runnable") == []
    end

    test "counts a library type above an interface or a super class of the class" do
      classes = [
        interface("a.Job", interfaces: ["java.lang.Runnable"]),
        class("a.Worker", super: "java.lang.Thread", methods: [method("run")]),
        class("a.Sub", super: "a.Worker", methods: [method("extra")]),
        class("a.Task", interfaces: ["a.Job"], methods: [method("run")])
      ]

      assert handed(classes, "a.Task", "java.lang.Runnable") == [{"a.Task", "run", "()V"}]

      assert handed(classes, "a.Sub", "java.lang.Thread") ==
               [{"a.Sub", "extra", "()V"}, {"a.Worker", "run", "()V"}]
    end

    test "a method that overrides an inherited method counts, one of the application does not" do
      classes = [
        class("a.Base", super: "lib.Template", methods: [method("own")]),
        class("a.Task", super: "a.Base", methods: [method("own"), method("hook")])
      ]

      # `a.Base#hook` is inherited from lib.Template, `a.Base#own` is declared.
      assert handed(classes, "a.Task", "lib.Template", [{"a.Base", "hook", "()V"}]) ==
               [{"a.Task", "hook", "()V"}, {"a.Task", "own", "()V"}]

      classes = [
        interface("a.Api", methods: [method("own", ["public", "abstract"])]),
        class("a.Task", super: "lib.Template", interfaces: ["a.Api"], methods: [method("own")])
      ]

      assert handed(classes, "a.Task", "lib.Template") == []
    end

    test "leaves out plain accessors, and takes a bridge for the method it calls" do
      get = %{name: "get", descriptor: "()Ljava/lang/String;", access: ["public"]}
      bridge = %{name: "get", descriptor: "()Ljava/lang/Object;", access: ["public", "bridge"]}
      name = %{name: "getName", descriptor: "()Ljava/lang/String;", access: ["public"]}

      classes = [
        interface("a.Source",
          methods: [%{bridge | access: ["public", "abstract"]}]
        ),
        class("a.Loader",
          interfaces: ["java.util.function.Supplier"],
          methods: [get, bridge, Map.put(name, :property, {:read, "name"})]
        ),
        class("a.Own", interfaces: ["a.Source", "java.lang.Runnable"], methods: [get, bridge])
      ]

      assert handed(classes, "a.Loader", "java.util.function.Supplier") ==
               [{"a.Loader", "get", "()Ljava/lang/String;"}]

      # The bridge implements a method of the application, so `get` does.
      assert handed(classes, "a.Own", "java.lang.Runnable") == []
    end
  end

  test "inherited methods are overridden and implemented like known ones" do
    classes = [
      interface("a.MyConsumer", interfaces: ["java.util.function.Consumer"]),
      class("a.Impl", interfaces: ["a.MyConsumer"], methods: [method("accept")]),
      class("a.Words", access: ["public", "abstract"], super: "java.util.AbstractList"),
      class("a.Letters", super: "a.Words", methods: [method("get")]),
      class("a.More", super: "a.Letters", methods: [method("get")]),
      class("a.Final", access: ["public", "final"], super: "java.util.AbstractList")
    ]

    refs = [
      {"a.MyConsumer", "accept", "()V"},
      {"a.Words", "get", "()V"},
      {"a.Letters", "size", "()V"},
      {"a.Final", "get", "()V"},
      {"a.Impl", "accept", "()V"}
    ]

    hierarchy = Hierarchy.new(classes) |> Hierarchy.inherit(refs)

    assert Hierarchy.inherited(hierarchy, {"a.Words", "get", "()V"}) == ["java.util.AbstractList"]
    assert Hierarchy.inherited(hierarchy, {"a.Impl", "accept", "()V"}) == nil
    assert Hierarchy.overridable?(hierarchy, {"a.MyConsumer", "accept", "()V"})
    refute Hierarchy.overridable?(hierarchy, {"a.Final", "get", "()V"})

    assert Hierarchy.overrides(hierarchy) == [
             {{"a.Impl", "accept", "()V"}, {"a.MyConsumer", "accept", "()V"}, [], :implements},
             {{"a.Letters", "get", "()V"}, {"a.Words", "get", "()V"}, [], :overrides},
             # The nearest: a known method rather than the inherited one.
             {{"a.More", "get", "()V"}, {"a.Letters", "get", "()V"}, [], :overrides}
           ]
  end

  test "a call that names an external type is inherited, and its implementations link to it" do
    classes = [
      class("a.Card", interfaces: ["x.Gateway"], methods: [method("charge")]),
      class("a.Cash", interfaces: ["x.Gateway"], methods: [method("charge")]),
      class("a.Sub", super: "x.Base", methods: [method("run")])
    ]

    hierarchy = Hierarchy.new(classes, ["x.Gateway", "x.Base", "x.Other"])
    charge = {"x.Gateway", "charge", "()V"}
    run = {"x.Base", "run", "()V"}

    assert Hierarchy.external(hierarchy) == %{"x.Base" => "class", "x.Gateway" => "interface"}
    assert Hierarchy.resolve(hierarchy, charge) == {:inherited, charge}
    assert Hierarchy.library_types(hierarchy, run) == {:overrides, ["x.Base"]}
    # Known elsewhere, but no class of the hierarchy extends or implements it.
    assert Hierarchy.resolve(hierarchy, {"x.Other", "m", "()V"}) == :unresolved
    # Not known to exist: as before.
    assert resolve(classes, "x.Gateway", "charge") == :unresolved

    hierarchy = Hierarchy.inherit(hierarchy, [charge, run])

    assert Hierarchy.inherited(hierarchy, charge) == ["x.Gateway"]
    assert Hierarchy.overridable?(hierarchy, charge)

    assert Hierarchy.overrides(hierarchy) == [
             {{"a.Card", "charge", "()V"}, charge, [], :implements},
             {{"a.Cash", "charge", "()V"}, charge, [], :implements},
             {{"a.Sub", "run", "()V"}, run, [], :overrides}
           ]
  end

  property "the result does not depend on the order of the classes" do
    classes = [
      interface("a.Hello", methods: [method("hi")]),
      interface("a.Warm", interfaces: ["a.Hello"], methods: [method("hi")]),
      interface("a.Z", methods: [method("m", ["public", "abstract"])]),
      interface("a.Y", methods: [method("m", ["public", "abstract"])]),
      class("a.Base", interfaces: ["a.Warm", "a.Z", "x.Lib"], methods: [method("b")]),
      class("a.Impl", super: "a.Base", interfaces: ["a.Hello", "a.Y", "x.Api"])
    ]

    refs = for c <- ["a.Impl", "a.Base", "a.Warm"], n <- ~w(hi m b x), do: {c, n, "()V"}
    expected = Enum.map(refs, &Hierarchy.resolve(Hierarchy.new(classes), &1))
    inherited = for {:inherited, ref} <- expected, do: ref
    assert {"a.Impl", "x", "()V"} in inherited

    check all(keys <- StreamData.list_of(StreamData.integer(), length: length(classes))) do
      shuffled = classes |> Enum.zip(keys) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
      assert Enum.map(refs, &Hierarchy.resolve(Hierarchy.new(shuffled), &1)) == expected

      assert Hierarchy.overrides(Hierarchy.new(shuffled)) ==
               Hierarchy.overrides(Hierarchy.new(classes))

      assert Hierarchy.overrides(
               Hierarchy.inherit(Hierarchy.new(shuffled), Enum.reverse(inherited))
             ) ==
               Hierarchy.overrides(Hierarchy.inherit(Hierarchy.new(classes), inherited))
    end
  end
end
