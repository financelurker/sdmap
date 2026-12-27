# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapGrpcJava.InterceptionsTest do
  # Not async: call counts would include other tests.
  use ExUnit.Case, async: false

  alias SdmapGrpcJava.Interceptions
  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  @apply "io.grpc.ServerInterceptors#intercept(Lio/grpc/BindableService;[Lio/grpc/ServerInterceptor;)V"
  @apply_list "io.grpc.ServerInterceptors#intercept(Lio/grpc/BindableService;Ljava/util/List;)V"

  defp create(class),
    do: %{"kind" => "create", "class" => "p." <> class, "method" => "p.#{class}#<init>()V"}

  defp call(key, from, more \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => key, "from" => from}, more)

  defp at(n), do: %{"node" => n}
  defp many(origins), do: %{"computed" => origins}

  defp method(name, nodes) do
    class = Element.new("unit", "app", "p.Server")

    Element.new("function", "app", "p.Server##{name}",
      parent: class.id,
      attributes: %{"control_flow" => %{"nodes" => nodes}}
    )
  end

  # What the methods apply, as {interceptor, scope, order}; `callers` has
  # the methods that call a method.
  defp read(methods, callers \\ %{}) do
    class = Element.new("unit", "app", "p.Server", attributes: %{"kind" => "class"})
    callers = Map.new(callers, fn {m, by} -> {m.id, Enum.map(by, & &1.id)} end)
    server = {"java.lang.Object", ["io.grpc.ServerInterceptor"]}
    client = {"java.lang.Object", ["io.grpc.ClientInterceptor"]}
    types = %{"p.Auth" => server, "p.Audit" => server, "p.Trace" => client}
    flow = [class] |> Classes.index(methods) |> SdmapJavaFlow.context(callers)

    for %{interceptor: "p." <> class} = i <- Interceptions.read(flow, methods, types),
        do: {class, i.scope, i.order}
  end

  # .addService(intercept(new Greeter(), new Auth()))
  # .addService(intercept(new Other(), new Audit()))
  test "an interceptor applies to the service of its own call only" do
    nodes = [
      create("Greeter"),
      create("Auth"),
      call(@apply, [at(0), many([at(1)])]),
      create("Other"),
      create("Audit"),
      call(@apply, [at(3), many([at(4)])])
    ]

    assert read([method("run()V", nodes)]) == [
             {"Auth", {:service, "p.Greeter"}, 0},
             {"Audit", {:service, "p.Other"}, 0}
           ]
  end

  test "one interceptor applies to every service it is given with; the last one runs first" do
    nodes = [
      create("Auth"),
      create("Greeter"),
      call(@apply, [at(1), many([at(0)])]),
      create("Other"),
      create("Audit"),
      call(@apply, [at(3), many([at(0), at(4)])])
    ]

    assert read([method("run()V", nodes)]) == [
             {"Auth", {:service, "p.Greeter"}, 0},
             {"Auth", {:service, "p.Other"}, 1},
             {"Audit", {:service, "p.Other"}, 0}
           ]
  end

  test "a service keeps its class through bindService() and other interceptors" do
    nodes = [
      create("Greeter"),
      call("p.Greeter#bindService()Lio/grpc/ServerServiceDefinition;", [], %{"on" => at(0)}),
      create("Auth"),
      call(@apply, [at(1), many([at(2)])]),
      create("Audit"),
      call(@apply, [at(3), many([at(4)])])
    ]

    assert read([method("run()V", nodes)]) == [
             {"Auth", {:service, "p.Greeter"}, 0},
             {"Audit", {:service, "p.Greeter"}, 0}
           ]
  end

  test "interceptors that a list is filled with count" do
    add = &call("java.util.List#add(Ljava/lang/Object;)Z", [at(&1)], %{"on" => at(0)})
    list = %{create("x") | "class" => "java.util.ArrayList"}

    nodes = [
      list,
      create("Auth"),
      add.(1),
      create("Audit"),
      add.(3),
      create("Greeter"),
      call(@apply_list, [at(5), at(0)])
    ]

    assert read([method("run()V", nodes)]) == [
             {"Auth", {:service, "p.Greeter"}, 1},
             {"Audit", {:service, "p.Greeter"}, 0}
           ]
  end

  # with(new Greeter(), new Auth()); with(new Other(), new Audit());
  test "a helper pairs what each of its callers hands over" do
    parameters = [%{"parameter" => 0}, many([%{"parameter" => 1}])]
    helper = method("with(LS;LI;)V", [call(@apply, parameters)])

    run =
      method("run()V", [
        create("Greeter"),
        create("Auth"),
        call(helper.key, [at(0), at(1)]),
        create("Other"),
        create("Audit"),
        call(helper.key, [at(3), at(4)])
      ])

    assert Enum.sort(read([helper, run], %{helper => [run]})) == [
             {"Audit", {:service, "p.Other"}, 0},
             {"Auth", {:service, "p.Greeter"}, 0}
           ]
  end

  test "builders take interceptors of their own side for the server and the channels" do
    nodes = [
      create("Auth"),
      call("io.grpc.ServerBuilder#intercept(Lio/grpc/ServerInterceptor;)V", [at(0)]),
      create("Trace"),
      call("io.grpc.ManagedChannelBuilder#intercept([Lio/grpc/ClientInterceptor;)V", [
        many([at(2)])
      ]),
      call("io.grpc.ClientInterceptors#intercept(Lio/grpc/Channel;[LI;)V", [
        at(3),
        many([at(2), at(0)])
      ]),
      call("p.Own#intercept(LI;)V", [at(0)])
    ]

    assert read([method("run()V", nodes)]) == [
             {"Auth", :server, nil},
             {"Trace", :channels, nil},
             {"Trace", :channels, 1}
           ]
  end

  test "the interceptors of n services are found in linear time" do
    server = fn n ->
      nodes =
        for i <- 0..(n - 1), node <- [create("S#{i}"), create("Auth"), i], do: node

      nodes =
        for {node, at} <- Enum.with_index(nodes),
            do:
              if(is_integer(node),
                do: call(@apply, [at(at - 2), many([at(at - 1)])]),
                else: node
              )

      [method("run()V", nodes)]
    end

    assert length(read(server.(50))) == 50

    [one, two] =
      for n <- [100, 200],
          do: SdmapTest.CallCount.total(Interceptions, fn -> read(server.(n)) end)

    assert two < 2.5 * one
  end
end
