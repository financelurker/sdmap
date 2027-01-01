# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.InSightTest do
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.{InSight, Objects}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @to "(La/Listener;)V"
  @list %{"field" => "all", "of" => %{"this" => true}}
  @add "java.util.List#add(Ljava/lang/Object;)Z"
  @next "java.util.Iterator#next()Ljava/lang/Object;"

  # An application with a bus: `add` puts its parameter into the private list, `fire` takes
  # from it, and Setup.run() adds an object of a.Mine. a.Other is never registered.
  # `options` change that.
  defp fire(options \\ []) do
    options =
      Keyword.merge(
        [
          name: "add",
          on: "a.Bus",
          complete?: true,
          interfaces: [],
          classes: [],
          add: [],
          fire: [],
          run: []
        ],
        options
      )

    initial = %{"kind" => "initial"}
    create = %{"kind" => "create", "class" => "java.util.ArrayList"}
    create = Map.put(create, "method", "java.util.ArrayList#<init>()V")
    store = %{"kind" => "write", "class" => "a.Bus", "field" => "all", "of" => %{"this" => true}}
    add = call(@add, @list, [%{"parameter" => 0}])

    iterate = [
      call("java.util.List#iterator()Ljava/util/Iterator;", @list, nil),
      call(@next, %{"node" => 1}, nil)
    ]

    bus = [
      method("<init>", "()V", [initial, create, Map.put(store, "value", %{"node" => 1})]),
      method(options[:name], @to, [initial, add | options[:add]], options),
      method("fire", "()V", [initial | iterate] ++ options[:fire])
    ]

    mine = options[:mine] || %{"kind" => "create", "class" => "a.Mine"}

    register =
      call("#{options[:on]}##{options[:name]}#{@to}", nil, [%{"node" => 1}])

    run = [initial, mine, register | options[:run]]
    lambda = method("lambda$run$0", "()V", [initial])

    classes =
      [
        class("a.Bus", bus, fields: [field()], interfaces: options[:interfaces]),
        class("a.Setup", [method("run", "()V", run), lambda]),
        class("a.Mine", []),
        class("a.Other", [])
      ] ++ options[:classes]

    [bus | _] = Objects.mark(classes, options[:complete?])
    nodes = List.last(bus.methods).control_flow["nodes"]
    Enum.at(nodes, 2)["objects"]
  end

  defp call(method, on, from) do
    node = %{"kind" => "call", "method" => method}
    node = if on, do: Map.put(node, "on", on), else: node
    if from, do: Map.put(node, "from", from), else: node
  end

  defp field,
    do: %{name: "all", descriptor: "Ljava/util/List;", access: ["private"], annotations: []}

  defp class(name, methods, options \\ []) do
    %{
      name: name,
      super: options[:super] || "java.lang.Object",
      interfaces: options[:interfaces] || [],
      annotations: [],
      fields: options[:fields] || [],
      methods: methods
    }
  end

  defp method(name, descriptor, nodes, options \\ []) do
    %{
      name: name,
      descriptor: descriptor,
      access: ["public"],
      annotations: options[:annotations] || [],
      parameter_annotations: options[:parameter_annotations] || [],
      control_flow: %{"nodes" => nodes, "edges" => [], "truncated" => false}
    }
  end

  @mine [%{"class" => "a.Mine"}]

  test "a list of listeners holds what the application registers" do
    assert fire() == @mine
    # By an interface of the application, or a class below the bus.
    registry = %{
      class("a.Registry", [%{method("add", @to, []) | access: ["abstract"]}])
      | super: nil
    }

    assert fire(on: "a.Registry", interfaces: ["a.Registry"], classes: [registry]) == @mine
    assert fire(on: "a.Sub", classes: [class("a.Sub", [], super: "a.Bus")]) == @mine

    # A lambda, and a field that a framework may fill, as values of the method there.
    lambda = %{"kind" => "call", "lambda" => true, "method" => "a.Setup#lambda$run$0()V"}
    assert fire(mine: lambda) == [%{"at" => "a.Setup#run()V", "value" => %{"node" => 1}}]
  end

  test "nothing is said where code out of sight may register" do
    # A library, which other code uses.
    assert fire(complete?: false) == nil
    # A method that a library declares, or that a framework finds.
    assert fire(interfaces: ["org.lib.Registry"]) == nil
    below = class("a.Sub", [], super: "a.Bus", interfaces: ["org.lib.Registry"])
    assert fire(classes: [below]) == nil
    assert fire(annotations: [%{type: "org.lib.Hook"}]) == nil
    assert fire(parameter_annotations: [[%{type: "org.lib.Value"}]]) == nil
    assert fire(name: "setListener") == nil
    # A reference to the method, which any code may call then.
    reference = %{"kind" => "call", "lambda" => true, "method" => "a.Bus#add" <> @to}
    assert fire(run: [reference]) == nil
    # An object of a library, and one that nothing tells.
    assert fire(mine: %{"kind" => "create", "class" => "org.lib.Mine"}) == nil
    assert fire(mine: call("org.lib.Some#get()La/Listener;", nil, nil)) == nil
  end

  test "nothing is said where reflection may call the method" do
    find =
      "java.lang.Class#getMethod(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;"

    by = &fire(run: [call(find, nil, [&1])])

    assert by.(%{"constant" => "\"add\""}) == nil
    assert by.(%{"constant" => "\"other\""}) == @mine
    assert by.(%{"parameter" => 0}) == nil
    all = "java.lang.Class#getDeclaredMethods()[Ljava/lang/reflect/Method;"
    assert fire(run: [call(all, nil, nil)]) == nil
  end

  test "nothing is said of a list that other code gets" do
    assert fire(fire: [%{"kind" => "return", "value" => @list}]) == nil
    assert fire(add: [call("org.lib.Tool#fill(Ljava/util/List;)V", nil, [@list])]) == nil
    # Another list in the same class is no other code.
    other = %{"field" => "more", "of" => %{"this" => true}}
    assert fire(add: [call("org.lib.Tool#fill(Ljava/util/List;)V", nil, [other])]) == @mine
  end

  test "the work grows with the classes that share an interface, not with their square" do
    count = fn n ->
      port = class("a.Port", [%{method("take", @to, []) | access: ["abstract"]}])

      classes =
        for i <- 1..n,
            do: class("a.C#{i}", [method("take", @to, [])], interfaces: ["a.Port"])

      SdmapTest.CallCount.total([InSight], fn ->
        read = InSight.read([port | classes])
        for i <- 1..n, do: InSight.run(read, "a.C#{i}#take" <> @to)
      end)
    end

    assert count.(200) < 2.5 * count.(100)
  end
end
