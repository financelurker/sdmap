# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLognetGrpc.Analyzer do
  @moduledoc """
  Analyzer `lognet_grpc`: gRPC services that LogNet's
  [grpc-spring-boot-starter](https://github.com/LogNet/grpc-spring-boot-starter)
  (`org.lognet`, Maven group `io.github.lognet`) registers, for each
  artifact the `jar` analyzer found.

  It builds on the `grpc_java` analyzer, which records which methods
  implement which gRPC method (`grpc.role: "implementation"`). LogNet
  registers the beans annotated `@GRpcService`
  (`org.lognet.springboot.grpc`); their implementing methods get an
  `exposes` link to an `operation` with technology `grpc`, in the
  namespace of the application's name (`spring.application.name`). Each
  such class gets a gRPC service `component` that represents the class's bean
  (the `spring` analyzer's, which runs before), or the class (`SdmapSdk.Grpc.services/4`).

  The name comes from the artifact's Spring configuration files
  (`application.properties`, `application.yml` and their profile
  variants), read with `SdmapSpringConfig.Values` and resolved per profile;
  each distinct namespace gets its own operation, whose `resolved_from`
  names the keys it came from. Secrets never reach the result.

  The setup of gRPC (`SdmapSdk.Grpc.setup/4`) holds the `server` that LogNet
  builds (key `lognet_grpc server`), with the `port` of `grpc.port`
  (default 6565) in the configuration without a profile. LogNet builds it
  itself, so it represents no methods. Interceptors are setup things too
  (key `lognet_grpc interceptor <class or method>`), representing their
  bean, class or bean method: those annotated `@GRpcGlobalInterceptor`
  link with `intercepts` (`global: true`, `order` from `@Order`) to every
  service whose `@GRpcService` keeps `applyGlobalInterceptors`, and those
  that `@GRpcService(interceptors = …)` names to that service.

  LogNet sets up no clients: its users build channels with plain
  grpc-java, which the `grpc_java` analyzer links.

  ## One source for each statement

  This analyzer links only what LogNet registers, never a method that an
  earlier analyzer already linked to the same gRPC method, and never a
  bean without `@GRpcService` (LogNet does not register it; Spring gRPC's
  beans are the `spring` analyzer's). An operation that an earlier
  analyzer created is linked, not created again.

  ## Options

  `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio`, as
  for the `jar` analyzer; they limit the reading of the configuration
  files.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.Zip
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpringConfig.Values

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)
  @service "org.lognet.springboot.grpc.GRpcService"
  @global "org.lognet.springboot.grpc.GRpcGlobalInterceptor"
  @order "org.springframework.core.annotation.Order"

  @impl true
  def type, do: "lognet_grpc"

  @impl true
  def sdk_version, do: "0.1.0"

  @doc "Needs the elements of `jar` and the enrichments of `grpc_java`."
  @impl true
  def requires, do: ["jar", "grpc_java"]

  @impl true
  def provides,
    do: [
      "carries:grpc",
      "component",
      "exposes:grpc",
      "intercepts",
      "operation:grpc",
      "represents"
    ]

  @doc """
  Reads the beans (`component`, `represents`) that a framework found, so
  that a service represents the bean of its class.
  """
  @impl true
  def reads,
    do: [
      "artifact",
      "unit",
      "component",
      "data_type",
      "exposes:grpc",
      "library",
      "function",
      "function.grpc",
      "operation:grpc",
      "represents",
      "requests:grpc"
    ]

  @doc """
  Applies if the `jar` analyzer found LogNet: a bundled library of the
  Maven group `io.github.lognet`, or a class annotated `@GRpcService`.
  """
  @impl true
  def applies?(input) do
    Enum.any?(input.elements, fn
      %{type: "library", attributes: %{"group" => "io.github.lognet"}} -> true
      %{type: "unit"} = class -> annotated?(class, @service)
      _ -> false
    end)
  end

  @impl true
  def validate_options(options) do
    errors =
      for {key, value} <- Enum.sort(options),
          error <- option_error(key, value),
          do: error

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp option_error(key, value) when key in @limit_keys do
    if is_integer(value) and value > 0, do: [], else: [{"/" <> key, "must be a positive integer"}]
  end

  defp option_error(key, _value),
    do: [{"/" <> key, "is not an option of the lognet_grpc analyzer"}]

  @impl true
  def analyze(input) do
    limits =
      Map.merge(
        Zip.default_limits(),
        Map.new(input.options, fn {k, v} -> {String.to_existing_atom(k), v} end)
      )

    artifacts = for e <- input.elements, e.type == "artifact", into: %{}, do: {e.source, e}
    by_id = Map.new(input.elements, &{&1.id, &1})

    results =
      for source <- Enum.sort_by(input.sources, & &1.id),
          source.type == "jar",
          artifact = artifacts[source.id],
          artifact != nil,
          do: analyze_artifact(artifact, input, by_id, limits)

    {:ok,
     %Contribution{
       elements: results |> Enum.flat_map(& &1.elements) |> Enum.sort_by(& &1.id),
       links:
         results
         |> Enum.flat_map(& &1.links)
         |> Enum.uniq_by(&Link.sort_key/1)
         |> Enum.sort_by(&Link.sort_key/1),
       enrichments: [],
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  @empty %{elements: [], links: [], diagnostics: []}

  defp analyze_artifact(artifact, input, by_id, limits) do
    elements = Enum.filter(input.elements, &(&1.source == artifact.source))

    case services(elements, input.links, by_id) do
      [] ->
        @empty

      uses ->
        case config(artifact, input.read, limits) do
          {:ok, values} ->
            build(artifact, uses, values, by_id, input.links)

          {:error, reason} ->
            loc = %{"source" => artifact.source, "item" => "artifact"}

            %{
              @empty
              | diagnostics: [
                  Diagnostic.warning(:invalid_jar, "cannot read the JAR: #{reason}", loc)
                ]
            }
        end
    end
  end

  ## Services

  # The implementing methods of the artifact's own classes annotated
  # `@GRpcService`, as uses of their gRPC methods, sorted; without the
  # methods that earlier analyzers already linked to the same gRPC method.
  defp services(elements, links, by_id) do
    classes =
      for e <- elements,
          e.type == "unit",
          not Map.has_key?(e.attributes, "origin"),
          annotated?(e, @service),
          into: MapSet.new(),
          do: e.id

    linked =
      for l <- links,
          l.type in ["exposes", "requests"],
          %{attributes: %{"contract" => %{"technology" => "grpc", "address" => address}}} <-
            [by_id[l.to]],
          into: MapSet.new(),
          do: {l.from, address}

    for m <- elements,
        m.type == "function",
        MapSet.member?(classes, m.parent),
        %{"role" => "implementation", "address" => address} = grpc <- [m.attributes["grpc"]],
        not MapSet.member?(linked, {m.id, address}),
        do: %{method: m, rpc: Map.take(grpc, ["address", "streaming", "request", "response"])}
  end

  defp annotated?(element, type),
    do: Enum.any?(element.attributes["annotations"] || [], &(&1["type"] == type))

  ## Configuration

  defp config(artifact, read, limits) do
    case classpath_root(artifact) do
      nil ->
        {:ok, Values.read([])}

      prefix ->
        with {:ok, bytes} <- read.(artifact.source, "artifact"),
             {:ok, entries, _problems} <- Zip.entries(bytes, limits) do
          {:ok, Values.read(config_files(bytes, entries, prefix))}
        end
    end
  end

  defp config_files(bytes, entries, prefix) do
    for e <- entries,
        String.starts_with?(e.name, prefix),
        path = String.replace_prefix(e.name, prefix, ""),
        SdmapSpringConfig.config_file(path) != :error,
        {:ok, content} <- [Zip.read(bytes, e)],
        do: %{path: path, entry: e.name, content: content}
  end

  # An EAR holds its classes in its modules, which have maps of their own.
  defp classpath_root(artifact) do
    case artifact.attributes["layout"] do
      "spring-boot" -> "BOOT-INF/classes/"
      "war" -> "WEB-INF/classes/"
      "ear" -> nil
      _ -> ""
    end
  end

  ## Building

  defp build(artifact, uses, values, by_id, existing) do
    namespaces = server_namespaces(values, Values.profiles(values))

    found =
      for use <- uses,
          {namespace, from} <- namespaces,
          do: %{key: {namespace, use.rpc["address"]}, use: use, from: from}

    groups = found |> Enum.group_by(& &1.key) |> Enum.sort()

    operations =
      for {{namespace, address} = key, [first | _] = group} <- groups,
          into: %{},
          do: {key, operation(artifact, namespace, address, first.use, group)}

    links =
      for {key, group} <- groups,
          method_id <- group |> Enum.map(& &1.use.method.id) |> Enum.uniq() |> Enum.sort(),
          do: Link.new("exposes", method_id, operations[key].id, %{})

    elements =
      for {_, e} <- Enum.sort_by(operations, &elem(&1, 0)),
          not Map.has_key?(by_id, e.id),
          do: e

    all = Map.merge(by_id, Map.new(elements, &{&1.id, &1}))
    created = MapSet.new(elements, & &1.id)

    carries =
      for {key, [first | _]} <- groups,
          op = operations[key],
          MapSet.member?(created, op.id),
          rpc = first.use.rpc,
          link <- SdmapSdk.Grpc.carries(op, rpc["request"], rpc["response"], all),
          do: link

    {services, represents} = SdmapSdk.Grpc.services(artifact, links, all, existing)
    represented = SdmapSdk.Grpc.representatives(all, existing)

    interceptors = interceptors(Map.values(by_id), artifact, uses, by_id)

    {setup, builds} =
      SdmapSdk.Grpc.setup(
        artifact,
        [server(values)] ++ for(i <- interceptors, do: interceptor_thing(i, represented)),
        Map.merge(all, Map.new(services, &{&1.id, &1})),
        existing ++ represents
      )

    intercepts =
      for i <- interceptors,
          {class, global} <- i.services,
          do:
            SdmapSdk.Grpc.intercepts(
              artifact,
              "lognet_grpc",
              i.id,
              SdmapSdk.Grpc.service_key(class),
              from: SdmapSdk.Grpc.intercept_call(artifact, i.id, all),
              global: global,
              order: i.order
            )

    %{
      elements: elements ++ services ++ setup,
      links:
        links ++ carries ++ represents ++ builds ++ Enum.uniq_by(intercepts, &Link.sort_key/1),
      diagnostics: []
    }
  end

  ## Interceptors

  # The interceptors that LogNet applies to the services of `uses`, sorted
  # by id: classes and bean methods annotated `@GRpcGlobalInterceptor`
  # apply to every service whose `@GRpcService` keeps
  # `applyGlobalInterceptors` (the default), and the own classes that a
  # service's `interceptors` names apply to that service. Each carries the
  # `{service class, global}` pairs it applies to and its `@Order`.
  defp interceptors(elements, artifact, uses, by_id) do
    own =
      for e <- elements,
          e.source == artifact.source,
          not Map.has_key?(e.attributes, "origin"),
          do: e

    classes = for e <- own, e.type == "unit", into: %{}, do: {e.key, e}

    services =
      for u <- uses,
          %{type: "unit"} = class <- [by_id[u.method.parent]],
          uniq: true,
          do: {class.key, service_annotation(class)}

    accepting =
      for {class, a} <- Enum.sort(services),
          a["applyGlobalInterceptors"] != false,
          do: {class, true}

    global =
      for e <- own,
          e.type in ["unit", "function"],
          e.type == "unit" or Map.has_key?(classes, parent_key(e)),
          annotated?(e, @global),
          do: {e, accepting}

    named =
      for {service, a} <- services,
          %{"class" => name} <- List.wrap(a["interceptors"]),
          %{} = class <- [classes[name]],
          do: {class, [{service, false}]}

    (global ++ named)
    |> Enum.group_by(fn {e, _} -> e.key end)
    |> Enum.sort()
    |> Enum.map(fn {key, [{e, _} | _] = same} ->
      pairs = same |> Enum.flat_map(&elem(&1, 1)) |> merge_pairs()
      %{id: key, element: e, name: name(e), order: order(e), services: pairs}
    end)
  end

  # A service that a global interceptor reaches is reached globally.
  defp merge_pairs(pairs) do
    pairs
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {class, globals} -> {class, Enum.any?(globals)} end)
    |> Enum.sort()
  end

  defp service_annotation(class) do
    Enum.find_value(class.attributes["annotations"] || [], %{}, fn
      %{"type" => @service} = a -> a["values"] || %{}
      _ -> nil
    end)
  end

  defp parent_key(method), do: method.key |> String.split("#", parts: 2) |> hd()

  defp name(%{type: "function"} = m),
    do: m.key |> String.split("#", parts: 2) |> List.last() |> String.split("(") |> hd()

  defp name(class), do: class.name

  defp order(element) do
    Enum.find_value(element.attributes["annotations"] || [], fn
      %{"type" => @order, "values" => %{"value" => v}} when is_integer(v) -> v
      _ -> nil
    end)
  end

  # An interceptor stands for its bean (or class), or the bean method that
  # builds it. LogNet's interceptors are server interceptors.
  defp interceptor_thing(i, represented) do
    stands_for =
      if i.element.type == "unit",
        do: SdmapSdk.Grpc.representative(i.element, represented),
        else: i.element

    SdmapSdk.Grpc.interceptor("lognet_grpc", i.id, i.name, "server", [stands_for])
  end

  defp server(values) do
    case Values.resolve_profile(values, "default", "${grpc.port:6565}") do
      {:ok, port, sources} ->
        SdmapSdk.Grpc.server("lognet_grpc", port, resolved_from("port", sources))

      {:error, _} ->
        SdmapSdk.Grpc.server("lognet_grpc", nil, [])
    end
  end

  # The namespaces of the application's own services, one per distinct
  # namespace over the profiles, with the keys they came from.
  defp server_namespaces(values, profiles) do
    profiles
    |> Enum.map(fn profile ->
      case Values.resolve_profile(values, profile, "${spring.application.name}") do
        {:ok, name, sources} ->
          {Contract.namespace(String.trim(name)), resolved_from("namespace", sources)}

        {:error, _} ->
          {nil, []}
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {namespace, froms} -> {namespace, List.flatten(froms)} end)
    |> Enum.sort_by(&(elem(&1, 0) || ""))
  end

  defp resolved_from(part, sources) do
    for s <- sources,
        do: %{"part" => part, "key" => s.key, "file" => s.file, "profile" => s.profile}
  end

  defp operation(artifact, namespace, address, use, group) do
    [service, method] = String.split(address, "/", parts: 2)

    resolved =
      group
      |> Enum.flat_map(& &1.from)
      |> Enum.uniq()
      |> Enum.sort_by(&{&1["part"], &1["key"], &1["file"], &1["profile"]})

    Element.new("operation", artifact.source, Contract.key("grpc", namespace, address),
      name: SdmapSdk.Grpc.names(address)["short_name"],
      parent: artifact.id,
      layers: ["grpc"],
      attributes:
        compact(%{
          "contract" => Contract.attribute("call", "grpc", namespace, address),
          "resolved_from" => resolved,
          "grpc" =>
            compact(%{
              "service" => service,
              "method" => method,
              "streaming" => use.rpc["streaming"]
            })
        })
        |> Map.merge(SdmapSdk.Grpc.names(address))
    )
  end

  defp compact(map) do
    map |> Enum.reject(fn {_, v} -> is_nil(v) or v == [] end) |> Map.new()
  end
end
