# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcSpring.Analyzer do
  @moduledoc """
  Analyzer `grpc_spring`: gRPC services and clients that
  [grpc-spring](https://github.com/grpc-ecosystem/grpc-spring)
  (`net.devh`, the `grpc-spring-boot-starter`) sets up, for each artifact
  the `jar` analyzer found.

  It builds on the `grpc_java` analyzer, which records what generated
  methods stand for, which methods implement a gRPC method and which call
  one on which stub. It finds the services that grpc-spring registers and
  the stubs it injects (see `SdmapGrpcSpring.Uses`) and links them, each to
  an `operation` with technology `grpc`:

    * `exposes` from the implementing methods of `@GrpcService` classes
      and of classes that `@GrpcService` bean methods return; the
      namespace is the application's name (`spring.application.name`)
    * `requests` from methods that call a stub that grpc-spring injects
      (`@GrpcClient`, `@GrpcClientBean`); the namespace is the host of
      the client's address (`grpc.client.<name>.address`, else
      `grpc.client.GLOBAL.address`, else the client name itself, as
      grpc-spring uses it), by `SdmapSpec.Contract.grpc_namespace/1`. A
      call whose client the bytecode does not tell (several clients of
      the stub's type in one class) gets a link for each, with
      `heuristic: true`. A `requests` link names the channels of its
      clients (`clients`), so that what intercepts them runs there, and
      the source lines of its stub calls (`lines`) that `grpc_java`
      recorded.

  For each class with exposing methods, it adds a gRPC service
  `component` that represents the class's bean (the `spring` analyzer's,
  which runs before), or the class (`SdmapSdk.Grpc.services/4`).

  The setup of gRPC (`SdmapSdk.Grpc.setup/4`) holds what grpc-spring builds,
  with the configuration without a profile: the `server` (key
  `grpc_spring server`) if it registers services, with the `port` of
  `grpc.server.port` (default 9090), and a `channel` for each client name
  that the code uses or `grpc.client.<name>.…` configures (key
  `grpc_spring channel <name>`), with its address as `target` and its
  `namespace`. grpc-spring builds them itself, so they represent no
  methods. It also holds the interceptors that grpc-spring applies
  (`SdmapGrpcSpring.Interceptors`, key `grpc_spring interceptor <class or
  method>`), each representing its bean, class or bean method, with
  `intercepts` links to the services and channels they apply to.

  Configuration values come from the artifact's Spring configuration
  files (`application.properties`, `application.yml` and their profile
  variants), read with `SdmapSpringConfig.Values`; placeholders are
  resolved per profile, and each distinct namespace gets its own
  operation, whose `resolved_from` names the keys it came from. Secrets
  never reach the result: values of secret keys are not used.

  ## One source for each statement

  `grpc_java` links only what plain grpc-java code sets up completely
  itself; other framework analyzers (such as `spring` for Spring gRPC)
  link what their framework sets up. This analyzer links only what
  grpc-spring registers or injects, and never a method that an earlier
  analyzer already linked to the same gRPC method. An operation that an
  earlier analyzer created is linked, not created again.

  ## Options

  `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio`, as
  for the `jar` analyzer; they limit the reading of the configuration
  files.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapGrpcSpring.{Interceptors, Uses}
  alias SdmapJavaArchive.Zip
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpringConfig.Values

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)

  @impl true
  def type, do: "grpc_spring"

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
      "represents",
      "requests:grpc"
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
  Applies if the `jar` analyzer found grpc-spring: a bundled library of the
  Maven group `net.devh`, or a class, method or field annotated with one
  of its annotations.
  """
  @impl true
  def applies?(input) do
    types = MapSet.new(Uses.annotation_types())

    Enum.any?(input.elements, fn
      %{type: "library", attributes: %{"group" => "net.devh"}} -> true
      %{type: type, attributes: attrs} when type in ["unit", "function"] -> devh?(attrs, types)
      _ -> false
    end)
  end

  defp devh?(attributes, types) do
    annotations =
      (attributes["annotations"] || []) ++
        Enum.flat_map(attributes["fields"] || [], &(&1["annotations"] || []))

    Enum.any?(annotations, &MapSet.member?(types, &1["type"]))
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
    do: [{"/" <> key, "is not an option of the grpc_spring analyzer"}]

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

    case Uses.find(elements, input.links, by_id) do
      [] ->
        @empty

      uses ->
        case config(artifact, input.read, limits) do
          {:ok, values} ->
            build(artifact, uses, values, by_id, input.links, interceptors(elements))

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

  defp interceptors(elements) do
    classes =
      elements
      |> Enum.filter(&(&1.type == "unit" and not Map.has_key?(&1.attributes, "origin")))
      |> Enum.sort_by(& &1.key)

    ids = MapSet.new(classes, & &1.id)

    methods_of =
      elements
      |> Enum.filter(&(&1.type == "function" and MapSet.member?(ids, &1.parent)))
      |> Enum.sort_by(& &1.key)
      |> Enum.group_by(& &1.parent)

    Interceptors.find(classes, methods_of)
  end

  # A call is heuristic where every use behind it is; it names the
  # channels of the clients it goes through (`clients`).
  defp use_attributes(artifact, same) do
    clients =
      for u <- same,
          name = u.use.client,
          name != nil,
          uniq: true,
          do: SdmapSpec.Id.element_id("component", artifact.source, channel_key(name))

    lines = same |> Enum.flat_map(&Map.get(&1.use, :lines, [])) |> Enum.sort() |> Enum.dedup()

    %{}
    |> then(
      &if Enum.all?(same, fn u -> u.use.heuristic end),
        do: Map.put(&1, "heuristic", true),
        else: &1
    )
    |> then(&if clients == [], do: &1, else: Map.put(&1, "clients", Enum.sort(clients)))
    |> then(&if lines == [], do: &1, else: Map.put(&1, "lines", lines))
  end

  defp channel_key(name), do: SdmapSdk.Grpc.channel_key("grpc_spring", name)

  defp build(artifact, uses, values, by_id, existing, interceptors) do
    profiles = Values.profiles(values)
    servers = server_namespaces(values, profiles)

    found =
      for use <- uses,
          {namespace, from} <- namespaces(use, values, profiles, servers),
          uniq: true,
          do: %{key: {namespace, use.rpc["address"]}, use: use, from: from}

    groups = found |> Enum.group_by(& &1.key) |> Enum.sort()

    operations =
      for {{namespace, address} = key, [first | _] = group} <- groups,
          into: %{},
          do: {key, operation(artifact, namespace, address, first.use, group)}

    links =
      for {key, group} <- groups,
          {_, [u | _] = same} <-
            group |> Enum.group_by(&{&1.use.link, &1.use.method.id}) |> Enum.sort(),
          do:
            Link.new(
              u.use.link,
              u.use.method.id,
              operations[key].id,
              use_attributes(artifact, same)
            )

    elements =
      for {_, e} <- Enum.sort_by(operations, &elem(&1, 0)),
          not Map.has_key?(by_id, e.id),
          do: e

    all = Map.merge(by_id, Map.new(elements, &{&1.id, &1}))
    carries = carries(groups, operations, elements, all)
    {services, represents} = SdmapSdk.Grpc.services(artifact, links, all, existing)

    names = client_names(uses, values)

    {setup, builds} =
      SdmapSdk.Grpc.setup(
        artifact,
        setup_things(uses, values, names) ++
          for(i <- interceptors, do: interceptor_thing(i, all, existing)),
        Map.merge(all, Map.new(services, &{&1.id, &1})),
        existing ++ represents
      )

    %{
      elements: elements ++ services ++ setup,
      links:
        links ++
          carries ++ represents ++ builds ++ intercepts(artifact, interceptors, uses, names, all),
      diagnostics: []
    }
  end

  # The messages that each new operation takes and gives, as `grpc_java`
  # recorded them.
  defp carries(groups, operations, new, by_id) do
    created = MapSet.new(new, & &1.id)

    for {key, [first | _]} <- groups,
        op = operations[key],
        MapSet.member?(created, op.id),
        rpc = first.use.rpc,
        link <- SdmapSdk.Grpc.carries(op, rpc["request"], rpc["response"], by_id),
        do: link
  end

  ## Interceptors

  # An interceptor stands for its bean (or class), or the bean method that
  # builds it.
  defp interceptor_thing(i, by_id, existing) do
    represented =
      if i.element.type == "unit",
        do: SdmapSdk.Grpc.representative(i.element, by_id, existing),
        else: i.element

    SdmapSdk.Grpc.interceptor("grpc_spring", i.id, i.name, i.side, [represented])
  end

  # Global server interceptors apply to every grpc-spring service, global
  # client interceptors to every client's channel, the others to the
  # services or clients that name them.
  defp intercepts(artifact, interceptors, uses, names, by_id) do
    services =
      for u <- uses,
          u.link == "exposes",
          uniq: true,
          do: u.method.key |> String.split("#", parts: 2) |> hd()

    for i <- interceptors,
        {to_key, global} <- intercepted(i, Enum.sort(services), names),
        uniq: true,
        do:
          SdmapSdk.Grpc.intercepts(artifact, "grpc_spring", i.id, to_key,
            from: SdmapSdk.Grpc.intercept_call(artifact, i.id, by_id),
            global: global,
            order: i.order
          )
  end

  defp intercepted(%{applies: :all, side: "server"}, services, _names),
    do: for(c <- services, do: {SdmapSdk.Grpc.service_key(c), true})

  defp intercepted(%{applies: :all, side: "client"}, _services, names),
    do: for(n <- names, do: {SdmapSdk.Grpc.channel_key("grpc_spring", n), true})

  defp intercepted(%{applies: {:services, classes}}, services, _names),
    do: for(c <- classes, c in services, do: {SdmapSdk.Grpc.service_key(c), false})

  defp intercepted(%{applies: {:clients, clients}}, _services, names),
    do: for(n <- clients, n in names, do: {SdmapSdk.Grpc.channel_key("grpc_spring", n), false})

  ## Setup

  # What grpc-spring builds: the server, if it registers services, and a
  # channel for each client name that the code uses or the configuration
  # names (`grpc.client.<name>.…`, not `GLOBAL`), with the values of the
  # configuration without a profile.
  defp setup_things(uses, values, names) do
    server =
      if Enum.any?(uses, &(&1.link == "exposes")) do
        case Values.resolve_profile(values, "default", "${grpc.server.port:9090}") do
          {:ok, port, sources} ->
            [SdmapSdk.Grpc.server("grpc_spring", port, resolved_from("port", sources))]

          {:error, _} ->
            [SdmapSdk.Grpc.server("grpc_spring", nil, [])]
        end
      else
        []
      end

    channels =
      for name <- names do
        {target, from} = client_address(values, "default", name)
        channel = SdmapSdk.Grpc.channel("grpc_spring", name, target, from)

        # Without an address, grpc-spring takes the name as one, as the
        # namespaces of the client's operations do.
        case Contract.grpc_namespace(name) do
          nil -> channel
          ns -> update_in(channel.members, &Map.put_new(&1, "namespace", ns))
        end
      end

    server ++ channels
  end

  # The client names that the code uses or the configuration names
  # (`grpc.client.<name>.…`, not `GLOBAL`), sorted.
  defp client_names(uses, values) do
    configured =
      for profile <- Values.profiles(values),
          {key, _} <- Values.effective(values, profile),
          [_, name] <- [Regex.run(~r/\Agrpc\.client\.([^.]+)\./, key)],
          name != "GLOBAL",
          do: name

    (configured ++ for(u <- uses, u.client != nil, do: u.client))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The address of a client in one profile, as configured, with where it
  # came from; as `client_namespace/3` finds it.
  defp client_address(values, profile, name) do
    keys = ["grpc.client.#{name}.address", "grpc.client.GLOBAL.address"]
    fallback = if String.contains?(name, [":", "/"]), do: name, else: nil

    Enum.find_value(keys, {fallback, []}, fn key ->
      case Values.resolve_profile(values, profile, "${#{key}}") do
        {:ok, address, sources} -> {address, resolved_from("target", sources)}
        {:error, _} -> nil
      end
    end)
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

  defp namespaces(%{client: nil}, _values, _profiles, servers), do: servers

  defp namespaces(%{client: client}, values, profiles, _servers) do
    for profile <- profiles, uniq: true, do: client_namespace(values, profile, client)
  end

  @doc """
  The namespace of a grpc-spring client in one profile, with where it came
  from: the host of `grpc.client.<name>.address`, else of
  `grpc.client.GLOBAL.address`, else of the name itself.
  """
  @spec client_namespace(Values.t(), String.t(), String.t()) ::
          {String.t() | nil, [%{String.t() => String.t()}]}
  def client_namespace(values, profile, name) do
    # A name with `:` is no key: it would read as the default of a placeholder.
    keys =
      if String.contains?(name, ":"),
        do: ["grpc.client.GLOBAL.address"],
        else: ["grpc.client.#{name}.address", "grpc.client.GLOBAL.address"]

    Enum.find_value(keys, {Contract.grpc_namespace(name), []}, fn key ->
      case Values.resolve_profile(values, profile, "${#{key}}") do
        {:ok, address, sources} ->
          {Contract.grpc_namespace(address), resolved_from("namespace", sources)}

        {:error, _} ->
          nil
      end
    end)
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
