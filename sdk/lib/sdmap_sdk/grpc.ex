# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Grpc do
  @moduledoc """
  Helpers for the abstractions that the specification defines for the
  technology `grpc` (`spec/docs/technologies/grpc.md`, "Abstractions"),
  so that every analyzer that links gRPC services builds them the same
  way and arrives at the same ids.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  @doc """
  The key of the service component of a class: `grpc <class name>`.

      iex> SdmapSdk.Grpc.service_key("org.example.GreeterService")
      "grpc org.example.GreeterService"
  """
  @spec service_key(String.t()) :: String.t()
  def service_key(class), do: "grpc " <> class

  @doc """
  How viewers name the operation with the address `address`: its
  `short_name`, without the package of the service, and what it is
  `shown_in`.

      iex> SdmapSdk.Grpc.names("org.example.v1.Greeter/Greet")
      %{"short_name" => "Greeter/Greet", "shown_in" => "gRPC API"}
  """
  @spec names(String.t()) :: %{String.t() => String.t()}
  def names(address) do
    [service, method] = String.split(address, "/", parts: 2)
    short = service |> String.split(".") |> List.last()
    %{"short_name" => short <> "/" <> method, "shown_in" => "gRPC API"}
  end

  @doc """
  The operation of the gRPC method with the address `address`
  (`<service>/<method>`) in `namespace`. `streaming` is its kind of
  streaming, if known, and `resolved_from` where the namespace came from,
  in any order.
  """
  @spec operation(Element.t(), String.t() | nil, String.t(), String.t() | nil, [map()]) ::
          Element.t()
  def operation(artifact, namespace, address, streaming, resolved_from \\ []) do
    [service, method] = String.split(address, "/", parts: 2)
    names = names(address)

    resolved_from =
      resolved_from
      |> Enum.uniq()
      |> Enum.sort_by(&{&1["part"], &1["key"], &1["file"], &1["profile"]})

    grpc = %{"service" => service, "method" => method}
    grpc = if streaming, do: Map.put(grpc, "streaming", streaming), else: grpc

    attributes =
      Map.merge(names, %{
        "contract" => Contract.attribute("call", "grpc", namespace, address),
        "grpc" => grpc
      })

    Element.new("operation", artifact.source, Contract.key("grpc", namespace, address),
      name: names["short_name"],
      parent: artifact.id,
      layers: ["grpc"],
      attributes:
        if(resolved_from == [],
          do: attributes,
          else: Map.put(attributes, "resolved_from", resolved_from)
        )
    )
  end

  @doc """
  The methods that `links` already link to a gRPC method (`exposes` or
  `requests`), each with its address, so that an analyzer does not link
  them again. `by_id` holds the elements of the map so far.
  """
  @spec linked([Link.t()], %{String.t() => Element.t()}) :: MapSet.t({String.t(), String.t()})
  def linked(links, by_id) do
    for l <- links,
        l.type in ["exposes", "requests"],
        %{attributes: %{"contract" => %{"technology" => "grpc", "address" => address}}} <-
          [by_id[l.to]],
        into: MapSet.new(),
        do: {l.from, address}
  end

  @doc """
  Whether a call of the generated stub class `stub` goes on before the
  answer is there: the asynchronous stub gives it to a `StreamObserver`, the
  future stub returns a future. The blocking stubs wait.

      iex> SdmapSdk.Grpc.asynchronous?("org.example.GreeterGrpc$GreeterStub")
      true
      iex> SdmapSdk.Grpc.asynchronous?("org.example.GreeterGrpc$GreeterFutureStub")
      true
      iex> SdmapSdk.Grpc.asynchronous?("org.example.GreeterGrpc$GreeterBlockingStub")
      false
      iex> SdmapSdk.Grpc.asynchronous?("org.example.BlockingGrpc$BlockingStub")
      true
  """
  @spec asynchronous?(String.t()) :: boolean()
  def asynchronous?(stub) do
    [outer | rest] = String.split(stub, "$", parts: 2)
    service = outer |> String.split(".") |> List.last() |> String.replace_suffix("Grpc", "")
    rest in [[service <> "Stub"], [service <> "FutureStub"]]
  end

  @doc """
  The service components for the `exposes` links among `links` that lead
  to `grpc` operations, with their `represents` links.

  There is one component per class that declares exposing methods. Its
  attribute `grpc` holds the `services` of the gRPC methods they serve,
  sorted. It represents the component that represents the class (such as
  a Spring bean), if `existing` has one, else the class: a service
  implementation is the service as a whole. `by_id` holds the elements of
  the map so far together with the new operations; `existing` are the
  links of the map so far, together with those of the caller's new
  components. A component that the map already has is not created again,
  and what something already represents gets no second `represents`
  link. The result is sorted.
  """
  @spec services(Element.t(), [Link.t()], %{String.t() => Element.t()}, [Link.t()]) ::
          {[Element.t()], [Link.t()]}
  def services(artifact, links, by_id, existing) do
    representers =
      for l <- existing, l.type == "represents", into: %{}, do: {l.to, l.from}

    exposing =
      for l <- links,
          l.type == "exposes",
          %{type: "function", parent: parent} <- [by_id[l.from]],
          %{type: "unit"} = class <- [by_id[parent]],
          %{attributes: %{"contract" => %{"technology" => "grpc", "address" => address}}} <-
            [by_id[l.to]],
          uniq: true,
          do: {class, address |> String.split("/") |> hd()}

    groups =
      exposing
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort_by(fn {class, _} -> class.key end)

    results =
      for {class, services} <- groups, do: service(artifact, class, services, by_id, representers)

    {Enum.flat_map(results, &elem(&1, 0)), Enum.flat_map(results, &elem(&1, 1))}
  end

  defp service(artifact, class, services, by_id, representers) do
    component =
      Element.new("component", artifact.source, service_key(class.key),
        name: class.name,
        parent: artifact.id,
        layers: ["grpc"],
        attributes: %{
          "framework" => "grpc",
          "stereotypes" => ["grpc_service"],
          "shown_in" => "gRPC",
          "grpc" => %{"services" => services |> Enum.uniq() |> Enum.sort()}
        }
      )

    target = represented_target(class, by_id, representers)

    represents =
      if target == nil or target == component.id or Map.has_key?(representers, target),
        do: [],
        else: [Link.new("represents", component.id, target)]

    {if(Map.has_key?(by_id, component.id), do: [], else: [component]), represents}
  end

  # The bean of the class, if a component represents it, else the class;
  # nil if something else represents the class.
  defp represented_target(class, by_id, representers) do
    case representers[class.id] do
      nil -> class.id
      from -> if match?(%{type: "component"}, by_id[from]), do: from, else: nil
    end
  end

  @doc """
  The setup components of gRPC (`SdmapSdk.Setup.things/5` for the
  technology `grpc`) for `things`, with their `represents` links.
  """
  @spec setup(Element.t(), [SdmapSdk.Setup.thing()], %{String.t() => Element.t()}, [Link.t()]) ::
          {[Element.t()], [Link.t()]}
  def setup(artifact, things, by_id, existing),
    do: SdmapSdk.Setup.things(artifact, {"grpc", "gRPC"}, things, by_id, existing)

  @doc """
  The server that a framework (`framework`, the analyzer's type) builds,
  as a setup thing with key `<framework> server`: `side: "server"` and the
  `port` as configured (a number if it is one). `resolved_from` names the
  configuration it came from; `methods` build it.

      iex> SdmapSdk.Grpc.server("lognet_grpc", "6565", []).members
      %{"side" => "server", "port" => 6565}
  """
  @spec server(String.t(), String.t() | nil, [map()], [Element.t()]) :: SdmapSdk.Setup.thing()
  def server(framework, port, resolved_from, methods \\ []) do
    port =
      case port && Integer.parse(String.trim(port)) do
        {n, ""} -> n
        _ -> port
      end

    %{
      framework: framework,
      key: framework <> " server",
      name: "gRPC server",
      kind: "server",
      members: %{"side" => "server", "port" => port},
      resolved_from: resolved_from,
      methods: methods
    }
  end

  @doc """
  A channel that a framework (`framework`, the analyzer's type) builds,
  as a setup thing with key `<framework> channel <name>`, with the
  members of `channel_members/2`.
  """
  @spec channel(String.t(), String.t(), String.t() | nil, [map()], [Element.t()]) ::
          SdmapSdk.Setup.thing()
  def channel(framework, name, target, resolved_from, methods \\ []) do
    %{
      framework: framework,
      key: channel_key(framework, name),
      name: name,
      kind: "channel",
      members: channel_members(name, target),
      resolved_from: resolved_from,
      methods: methods
    }
  end

  @doc """
  An interceptor that a framework (`framework`, the analyzer's type) sets
  up, as a setup thing with key `<framework> interceptor <class>`, kind
  `interceptor` and `side` (`server` or `client`). `represented` is what
  it stands for: the interceptor's bean, its class, or the `@Bean` method
  that builds it.
  """
  @spec interceptor(String.t(), String.t(), String.t(), String.t(), [Element.t()]) ::
          SdmapSdk.Setup.thing()
  def interceptor(framework, class, name, side, represented) do
    %{
      framework: framework,
      key: interceptor_key(framework, class),
      name: name,
      kind: "interceptor",
      members: %{"side" => side},
      resolved_from: [],
      methods: represented
    }
  end

  @doc """
  The key of an interceptor's setup component.

      iex> SdmapSdk.Grpc.interceptor_key("spring", "p.AuthInterceptor")
      "spring interceptor p.AuthInterceptor"
  """
  @spec interceptor_key(String.t(), String.t()) :: String.t()
  def interceptor_key(framework, class), do: framework <> " interceptor " <> class

  @server_call "(Lio/grpc/ServerCall;Lio/grpc/Metadata;Lio/grpc/ServerCallHandler;)Lio/grpc/ServerCall$Listener;"
  @client_call "(Lio/grpc/MethodDescriptor;Lio/grpc/CallOptions;Lio/grpc/Channel;)Lio/grpc/ClientCall;"

  @doc """
  The id of the method `interceptCall` of an interceptor class, as a server
  interceptor (`io.grpc.ServerInterceptor`) or a client interceptor
  (`io.grpc.ClientInterceptor`) declares it, if `by_id` holds it among the
  elements of `artifact`'s source; else `nil`, such as when the class
  inherits the method.
  """
  @spec intercept_call(Element.t(), String.t(), %{String.t() => Element.t()}) :: String.t() | nil
  def intercept_call(artifact, class, by_id) do
    [@server_call, @client_call]
    |> Enum.map(
      &SdmapSpec.Id.element_id("function", artifact.source, class <> "#interceptCall" <> &1)
    )
    |> Enum.find(&match?(%Element{type: "function"}, by_id[&1]))
  end

  @doc """
  An `intercepts` link from the code of an interceptor to a component of
  `artifact` with type `component` and key `to_key` (a service's,
  `service_key/1`, or a channel's). The code is the method `from`
  (`intercept_call/3`) if given, else the interceptor's component (by
  framework and class). The link has `stage: transport`,
  `mechanism: pipeline`, `phase: around`, `binding: global` and
  `global: true` if the interceptor applies to all of them (else
  `binding: registration`), `order` if one is known, and
  `heuristic: true` if it was found by a heuristic.
  """
  @spec intercepts(Element.t(), String.t(), String.t(), String.t(), keyword()) :: Link.t()
  def intercepts(artifact, framework, class, to_key, opts \\ []) do
    global = Keyword.get(opts, :global) && true

    attributes =
      for {k, v} <- [
            {"stage", "transport"},
            {"mechanism", "pipeline"},
            {"phase", "around"},
            {"binding", if(global, do: "global", else: "registration")},
            {"global", global},
            {"order", opts[:order]},
            {"heuristic", Keyword.get(opts, :heuristic) && true}
          ],
          v != nil and v != false,
          into: %{},
          do: {k, v}

    from =
      opts[:from] ||
        SdmapSpec.Id.element_id("component", artifact.source, interceptor_key(framework, class))

    Link.new(
      "intercepts",
      from,
      SdmapSpec.Id.element_id("component", artifact.source, to_key),
      attributes
    )
  end

  @doc """
  The key of the `data_type` of a message or enum: `grpc <full name>`.

      iex> SdmapSdk.Grpc.data_type_key("io.sdmap.greeter.v1.HelloRequest")
      "grpc io.sdmap.greeter.v1.HelloRequest"
  """
  @spec data_type_key(String.t()) :: String.t()
  def data_type_key(full_name), do: "grpc " <> full_name

  @doc """
  The `carries` links of a new gRPC `operation` to the messages it takes
  (`request`) and gives (`response`), given by full name (`nil` if not
  known), for those that `by_id` holds as `data_type` elements of the
  operation's source; one with the role `both` if it takes and gives the
  same message.
  """
  @spec carries(Element.t(), String.t() | nil, String.t() | nil, %{String.t() => Element.t()}) ::
          [Link.t()]
  def carries(operation, request, response, by_id) do
    for {role, name} <- [{"request", request}, {"response", response}],
        is_binary(name),
        id = SdmapSpec.Id.element_id("data_type", operation.source, data_type_key(name)),
        match?(%{type: "data_type"}, by_id[id]) do
      {id, {role, false}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {id, roles} ->
      Link.new("carries", operation.id, id, SdmapSpec.Carries.attributes(roles))
    end)
  end

  @doc """
  The `carries` links (`carries/4`) of those of `operations` that are among
  the elements `new`; the others have theirs from the analyzer that made
  them. Each operation comes with its gRPC method, as `grpc_java` records
  it (`request`, `response`).
  """
  @spec carries_of_new([{Element.t(), map()}], [Element.t()], %{String.t() => Element.t()}) ::
          [Link.t()]
  def carries_of_new(operations, new, by_id) do
    new = MapSet.new(new, & &1.id)

    for {operation, rpc} <- operations,
        MapSet.member?(new, operation.id),
        link <- carries(operation, rpc["request"], rpc["response"], by_id),
        do: link
  end

  @doc "The key of a channel's setup component, as `channel/5` makes it."
  @spec channel_key(String.t(), String.t()) :: String.t()
  def channel_key(framework, name), do: framework <> " channel " <> name

  @doc """
  What stands for a class (`represented`: `representatives/2`): the
  component that represents it (such as its bean), if there is one, else
  the class itself.
  """
  @spec representative(Element.t(), %{String.t() => Element.t()}) :: Element.t()
  def representative(class, represented), do: Map.get(represented, class.id, class)

  @doc """
  The component that represents each element, by the id of the element: of
  the `represents` `links` of components among the elements `by_id`, the
  first.
  """
  @spec representatives(%{String.t() => Element.t()}, [Link.t()]) :: %{String.t() => Element.t()}
  def representatives(by_id, links) do
    for %{type: "represents", to: to, from: from} <- links,
        %{type: "component"} = component <- [by_id[from]],
        reduce: %{},
        do: (found -> Map.put_new(found, to, component))
  end

  @doc """
  The members of a channel's `setup` attribute besides `kind`: its `name`
  (if any), its `target` as configured but without user info, query and
  fragment, and the `namespace` that the target gives
  (`SdmapSpec.Contract.grpc_namespace/1`). `nil` members are left out.

      iex> SdmapSdk.Grpc.channel_members("orders", "static://user:pw@Orders.Shop:9090?x=1")
      %{"name" => "orders", "target" => "static://Orders.Shop:9090", "namespace" => "orders.shop"}
      iex> SdmapSdk.Grpc.channel_members(nil, "dns:///pricing:443")
      %{"target" => "dns:///pricing:443", "namespace" => "pricing"}
  """
  @spec channel_members(String.t() | nil, String.t() | nil) :: %{String.t() => String.t()}
  def channel_members(name, target) do
    target = target && clean_target(target)

    for {k, v} <- [
          {"name", name},
          {"target", target},
          {"namespace", target && Contract.grpc_namespace(target)}
        ],
        v != nil,
        into: %{},
        do: {k, v}
  end

  defp clean_target(target) do
    target
    |> String.trim()
    |> String.split(["?", "#"], parts: 2)
    |> hd()
    |> String.replace(~r{\A([A-Za-z][A-Za-z0-9+.-]*://)[^/@]*@}, "\\1")
    |> String.replace(~r{\A[^/@:]+(:[^/@]*)?@}, "")
  end
end
