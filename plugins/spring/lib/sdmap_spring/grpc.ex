# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Grpc do
  @moduledoc """
  gRPC services and clients that [Spring gRPC](https://docs.spring.io/spring-grpc/reference/)
  (`org.springframework.grpc`, also built into Spring Boot 4) sets up.

  It builds on what the `grpc_java` analyzer recorded as enrichments: which
  methods implement which gRPC method (`grpc.role: "implementation"`) and
  which methods call which gRPC method on which stub (`grpc.requests`). It
  reads no generated code itself.

    * **Services:** the implementing methods of a class annotated
      `@GrpcService` (`org.springframework.grpc.server.service`), or of a
      Spring bean that implements a gRPC service (a `BindableService`) in an
      artifact that bundles Spring gRPC. They `exposes` the `grpc`
      operation in the namespace of the application (`spring.application.name`).
    * **Clients:** calls of stubs that Spring gRPC provides: stubs that
      `@ImportGrpcClients` imports (`types`/`value`, `basePackages`,
      `basePackageClasses`) on its channel `target` (default `default`),
      and stubs that a class builds (`newBlockingStub(…)` …) on a channel
      from `GrpcChannelFactory.createChannel("name")` (heuristic). They
      `requests` the operation in the namespace of the channel's target: the
      host of `spring.grpc.client.channel.<name>.target` (Spring Boot), else
      of `spring.grpc.client.channels.<name>.address` (Spring gRPC 1.0);
      a name that is an address (it holds `:` or `/`) is the target itself (`SdmapSpec.Contract.grpc_namespace/1`).
      Placeholders are resolved per profile, one request per distinct
      namespace, with the source lines of its stub calls (`lines`) that
      `grpc_java` recorded.

  The setup of gRPC holds what Spring gRPC builds, with the configuration
  without a profile: the `server` (key `spring server`) if it registers
  services, with the `port` of `spring.grpc.server.port` (default 9090),
  and a `channel` for each channel name that the code uses or the
  configuration names (key `spring channel <name>`, `channel_names/2`),
  with its `target` (`channel_target/3`) and `namespace`. Spring gRPC
  builds them itself, so they represent no methods; stubs and channels
  that the code builds with grpc-java are the `grpc_java` analyzer's.
  Interceptors that Spring gRPC applies (`interceptors/3`) are setup
  things too (key `spring interceptor <class or method>`).

  Calls of stubs on channels that the application's own `@Bean` methods
  build (`SdmapSpring.GrpcBeans`) are clients too, with or without Spring
  gRPC: they `requests` the operation in the namespace of the channel
  bean's target, per profile, heuristic, with `clients` naming the
  channel (key `spring channel <bean>`, a setup thing with the bean's
  `target`, representing its `@Bean` method).

  The `grpc_java` analyzer links what plain grpc-java code sets up itself.
  A method that it already linked to a gRPC method gets no second link
  here, and classes of other frameworks (such as grpc-spring's
  `@GrpcService`) are left to their analyzers, so that two analyzers never
  say different things about the same code.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapSpring.{Beans, Java}
  alias SdmapSpringConfig.Values, as: ConfigValues

  @grpc_service "org.springframework.grpc.server.service.GrpcService"
  @import_clients "org.springframework.grpc.client.ImportGrpcClients"
  @import_container "org.springframework.grpc.client.ImportGrpcClients$Container"
  @channel_factory "org.springframework.grpc.client.GrpcChannelFactory"
  @stub_factories ~w(newStub newBlockingStub newBlockingV2Stub newFutureStub)
  @global_interceptors [
    {"org.springframework.grpc.server.GlobalServerInterceptor", "server"},
    {"org.springframework.grpc.client.GlobalClientInterceptor", "client"}
  ]
  @order "org.springframework.core.annotation.Order"
  # Services of other frameworks built on grpc-java, which their own
  # analyzers describe.
  @other_services [
    "net.devh.boot.grpc.server.service.GrpcService",
    "org.lognet.springboot.grpc.GRpcService"
  ]

  @typedoc "A gRPC method as `grpc_java` records it: address and kind of call."
  @type rpc :: %{String.t() => String.t()}

  @typedoc """
  A use of a gRPC method: the method element, the link type, the gRPC
  method, the profile-independent channel name (`nil` for a service),
  whether it was found by a heuristic and, for a client, the places of its
  stub calls and whether they wait, as `grpc_java` recorded them.
  """
  @type use :: %{
          required(:method) => SdmapSdk.Element.t(),
          required(:link) => String.t(),
          required(:rpc) => rpc(),
          required(:channel) => String.t() | nil,
          required(:heuristic) => boolean(),
          optional(:found) => map(),
          optional(:target) => String.t(),
          optional(:clients) => [String.t()]
        }

  @doc """
  Whether the artifact uses Spring gRPC: it bundles a library of the Maven
  group `org.springframework.grpc` or one of Spring Boot's gRPC modules, or
  one of its classes carries a Spring gRPC annotation.
  """
  @spec spring_grpc?(Java.t(), [SdmapSdk.Element.t()]) :: boolean()
  def spring_grpc?(java, classes) do
    libraries =
      Enum.any?(Map.values(java.by_id), fn
        %{type: "library", attributes: %{"group" => "org.springframework.grpc"}} ->
          true

        %{type: "library", attributes: %{"group" => "org.springframework.boot", "artifact" => a}} ->
          String.starts_with?(a, "spring-boot-grpc") or
            String.starts_with?(a, "spring-boot-starter-grpc")

        _ ->
          false
      end)

    libraries or
      Enum.any?(classes, fn c ->
        annotations = Java.annotations(c)

        Java.has?(java, annotations, @grpc_service) or
          Java.has?(java, annotations, @import_clients)
      end)
  end

  @doc """
  The uses of gRPC methods that Spring gRPC sets up among `classes`, and
  `others` (such as calls through channel beans, `SdmapSpring.GrpcBeans`),
  sorted. `read` gives a class's class file bytes; `links` are the links
  of earlier analyzers.
  """
  @spec uses(
          Java.t(),
          [SdmapSdk.Element.t()],
          (SdmapSdk.Element.t() -> {:ok, binary()} | {:error, term()}),
          [SdmapSdk.Link.t()],
          [use()]
        ) :: [use()]
  def uses(java, classes, read, links, others \\ []) do
    found =
      if spring_grpc?(java, classes),
        do: services(java, classes) ++ clients(java, classes, read),
        else: []

    linked = linked(java, links)

    (found ++ others)
    |> Enum.reject(&MapSet.member?(linked, {&1.method.id, &1.rpc["address"]}))
    |> Enum.uniq()
    |> Enum.sort_by(
      &{&1.rpc["address"], &1.method.key, &1.link, &1.channel || "", &1[:target] || ""}
    )
  end

  # Methods that earlier analyzers already linked to a gRPC method.
  defp linked(java, links) do
    for l <- links,
        l.type in ["exposes", "requests"],
        %{attributes: %{"contract" => %{"technology" => "grpc", "address" => address}}} <-
          [java.by_id[l.to]],
        into: MapSet.new(),
        do: {l.from, address}
  end

  ## Services

  defp services(java, classes) do
    for class <- classes,
        is_list(get_in(class.attributes, ["grpc", "implements"])),
        annotations = Java.annotations(class),
        not Enum.any?(@other_services, &Java.has?(java, annotations, &1)),
        Java.has?(java, annotations, @grpc_service) or Beans.stereotypes(java, class) != [],
        method <- Java.methods(java, class),
        %{"role" => "implementation"} = grpc <- [method.attributes["grpc"]],
        do: %{
          method: method,
          link: "exposes",
          rpc: Map.take(grpc, ["address", "streaming", "request", "response"]),
          channel: nil,
          heuristic: false
        }
  end

  ## Clients

  defp clients(java, classes, read) do
    imports = imports(java, classes)
    factories = factory_channels(classes, read)

    for class <- classes,
        method <- Java.methods(java, class),
        request <- get_in(method.attributes, ["grpc", "requests"]) || [],
        stub = request["stub"],
        is_binary(stub),
        {channel, heuristic} <-
          imported_channels(imports, stub) ++
            Enum.map(Map.get(factories, outer(stub), []), &{&1, true}),
        uniq: true,
        do: %{
          method: method,
          link: "requests",
          rpc: Map.take(request, ["address", "streaming", "request", "response"]),
          channel: channel,
          heuristic: heuristic,
          found: Map.take(request, ["lines", "nodes", "synchronous"])
        }
  end

  # What `@ImportGrpcClients` imports: `{:class, name}` or `{:package,
  # name}`, each with its channel target.
  defp imports(java, classes) do
    for class <- classes,
        a <- import_annotations(java, Java.annotations(class)),
        target = Java.string(a, "target") || "default",
        what <- imported(a, class),
        do: {what, target}
  end

  defp import_annotations(java, annotations) do
    direct = Java.find(java, annotations, @import_clients)

    repeated =
      for c <- Java.find(java, annotations, @import_container),
          a <- Java.values(c, "value"),
          is_map(a),
          do: a

    direct ++ repeated
  end

  defp imported(a, class) do
    classes =
      for v <- Java.values(a, "types") ++ Java.values(a, "value"),
          %{"class" => name} <- [v],
          do: {:class, name}

    packages =
      for(p <- Java.values(a, "basePackages"), is_binary(p), do: {:package, p}) ++
        for %{"class" => name} <- Java.values(a, "basePackageClasses"),
            do: {:package, package(name)}

    if classes == [] and packages == [],
      do: [{:package, package(class.key)}],
      else: classes ++ packages
  end

  defp imported_channels(imports, stub) do
    for {what, target} <- imports, imports?(what, stub), do: {target, false}
  end

  defp imports?({:class, name}, stub), do: name == stub

  defp imports?({:package, package}, stub),
    do: stub == package or String.starts_with?(stub, package <> ".")

  defp package(class) do
    class |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
  end

  defp outer(stub), do: stub |> String.split("$", parts: 2) |> hd()

  # The channels that each generated outer class gets its stubs built on
  # from `GrpcChannelFactory.createChannel("name")`: the names passed in a
  # class that also calls a stub factory of that outer class.
  defp factory_channels(classes, read) do
    for(
      class <- classes,
      {:ok, bytes} <- [read.(class)],
      :binary.match(bytes, "org/springframework/grpc/client/GrpcChannelFactory") != :nomatch,
      {:ok, parsed} <- [ClassFile.parse(bytes)],
      names = channel_names(parsed),
      names != [],
      m <- parsed.methods,
      {owner, factory, _} <- m.calls,
      factory in @stub_factories,
      String.ends_with?(owner, "Grpc"),
      name <- names,
      uniq: true,
      do: {owner, name}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {outer, names} -> {outer, Enum.sort(names)} end)
  end

  defp channel_names(parsed) do
    for m <- parsed.methods,
        site <- ClassFile.call_sites(m, [{@channel_factory, "createChannel"}]),
        {:string, name} <- Enum.take(site.statement, 1),
        uniq: true,
        do: name
  end

  ## Interceptors

  @typedoc """
  An interceptor that Spring gRPC applies: `id` names it (the class, or
  the key of the `@Bean` method that builds it), `element` is that class
  or method, `side` is `server` or `client`, `order` the value of its
  `@Order` (if any), and `applies` says to what: `:all` (a global
  interceptor) or the classes of the services that name it.
  """
  @type interceptor :: %{
          id: String.t(),
          name: String.t(),
          element: SdmapSdk.Element.t(),
          side: String.t(),
          order: integer() | nil,
          applies: :all | [String.t()]
        }

  @doc """
  The interceptors that Spring gRPC applies among `classes`, sorted by
  `id`: classes and `@Bean` methods annotated `@GlobalServerInterceptor`
  or `@GlobalClientInterceptor` (global), and the own classes that a
  service's `@GrpcService(interceptors = …)` names. `uses` are the
  results of `uses/4`, whose services those are.
  """
  @spec interceptors(Java.t(), [SdmapSdk.Element.t()], [use()]) :: [interceptor()]
  def interceptors(java, classes, uses) do
    if spring_grpc?(java, classes) do
      services =
        for u <- uses,
            u.link == "exposes",
            %{type: "unit"} = class <- [java.by_id[u.method.parent]],
            uniq: true,
            do: class

      (global_classes(java, classes) ++
         global_beans(java, classes) ++ named(java, services))
      |> Enum.group_by(& &1.id)
      |> Enum.map(fn {_, [first | _] = same} -> merge_applies(first, same) end)
      |> Enum.sort_by(& &1.id)
    else
      []
    end
  end

  defp merge_applies(first, same) do
    applies =
      if Enum.any?(same, &(&1.applies == :all)),
        do: :all,
        else: same |> Enum.flat_map(& &1.applies) |> Enum.uniq() |> Enum.sort()

    %{first | applies: applies}
  end

  defp global_classes(java, classes) do
    for class <- classes,
        side <- global_sides(java, class),
        do: interceptor(java, class.key, class.name, class, side, :all)
  end

  defp global_beans(java, classes) do
    for class <- classes,
        method <- Java.methods(java, class),
        Beans.bean_method?(java, method),
        side <- global_sides(java, method),
        do: interceptor(java, method.key, Java.method_name(method), method, side, :all)
  end

  defp global_sides(java, element) do
    annotations = Java.annotations(element)
    for {type, side} <- @global_interceptors, Java.has?(java, annotations, type), do: side
  end

  # Own classes that services name in `@GrpcService(interceptors = …)`.
  defp named(java, services) do
    for service <- services,
        a <- Java.find(java, Java.annotations(service), @grpc_service),
        %{"class" => name} <- Java.values(a, "interceptors"),
        %{} = class <- [java.classes[name]],
        do: interceptor(java, name, class.name, class, "server", [service.key])
  end

  defp interceptor(java, id, name, element, side, applies) do
    order =
      java
      |> Java.find(Java.annotations(element), @order)
      |> Enum.flat_map(&Java.values(&1, "value"))
      |> Enum.find(&is_integer/1)

    %{id: id, name: name, element: element, side: side, order: order, applies: applies}
  end

  ## Namespaces

  @doc """
  The names of the channels that Spring gRPC builds, sorted: those that
  `uses` go through and those that the configuration names
  (`spring.grpc.client.channel.<name>.…`, `spring.grpc.client.channels.<name>.…`)
  in any profile.
  """
  @spec channel_names(ConfigValues.t(), [use()]) :: [String.t()]
  def channel_names(values, uses) do
    configured =
      for profile <- ConfigValues.profiles(values),
          {key, _} <- ConfigValues.effective(values, profile),
          [_, name] <- [Regex.run(~r/\Aspring\.grpc\.client\.channels?\.([^.]+)\./, key)],
          do: name

    (configured ++ for(u <- uses, u.channel != nil, do: u.channel))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  The target of a channel in one profile, as configured
  (`spring.grpc.client.channel.<name>.target`, else
  `spring.grpc.client.channels.<name>.address`, else the name itself if it
  is an address), with the configuration keys it was resolved from.
  """
  @spec channel_target(ConfigValues.t(), String.t(), String.t()) ::
          {String.t() | nil, [ConfigValues.source()]}
  def channel_target(values, profile, name) do
    # A name that is an address is the target itself; it is no key either,
    # since its `:` would read as the default of a placeholder.
    keys = if address(name), do: [], else: channel_keys(name)

    Enum.find_value(keys, {address(name), []}, fn key ->
      case ConfigValues.resolve_profile(values, profile, "${#{key}}") do
        {:ok, value, sources} -> {value, sources}
        {:error, _} -> nil
      end
    end)
  end

  defp channel_keys(name),
    do: [
      "spring.grpc.client.channel.#{name}.target",
      "spring.grpc.client.channels.#{name}.address"
    ]

  defp address(name), do: if(String.contains?(name, [":", "/"]), do: name, else: nil)

  @doc """
  The namespace of a channel in one profile, with the configuration keys
  it was resolved from: the host of the channel's configured target, or of
  its name if that is an address.
  """
  @spec channel_namespace(ConfigValues.t(), String.t(), String.t()) ::
          {String.t() | nil, [ConfigValues.source()]}
  def channel_namespace(values, profile, name) do
    {target, sources} = channel_target(values, profile, name)
    {target && SdmapSpec.Contract.grpc_namespace(target), sources}
  end
end
