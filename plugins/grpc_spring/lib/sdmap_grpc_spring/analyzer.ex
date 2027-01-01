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
  variants), or those of the applications that bundle it, read with
  `SdmapSpringConfig.Values`; placeholders are
  resolved per profile, and each distinct namespace gets its own
  operation, whose `resolved_from` names the keys it came from. Secrets
  never reach the result: values of secret keys are not used.

  An application and the JARs that only it bundles are analyzed as one
  (`SdmapJavaArchive.Applications`): a service, a client or an interceptor counts
  wherever its class is, and each element is in the JAR that it comes from.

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
  alias SdmapJavaArchive.{Applications, Unreadable, Zip}
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Link, Options}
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
  def validate_options(options), do: Options.check(options, &option_error/2)

  defp option_error(key, value) when key in @limit_keys do
    if is_integer(value) and value > 0, do: [], else: [{"/" <> key, "must be a positive integer"}]
  end

  defp option_error(key, _value),
    do: [{"/" <> key, "is not an option of the grpc_spring analyzer"}]

  @impl true
  def analyze(input), do: Unreadable.analyze(input, &analyzed/1)

  defp analyzed(input) do
    limits = Zip.limits(input.options)

    artifacts = for e <- input.elements, e.type == "artifact", into: %{}, do: {e.source, e}
    by_id = Map.new(input.elements, &{&1.id, &1})

    jars =
      for source <- Enum.sort_by(input.sources, & &1.id),
          source.type == "jar",
          artifact = artifacts[source.id],
          artifact != nil,
          do: artifact

    applications = Values.applications(jars, input.elements, input.read, limits)

    context = %{
      by_id: by_id,
      by_source: Enum.group_by(input.elements, & &1.source),
      linked: SdmapSdk.Grpc.linked(input.links, by_id),
      limits: limits,
      applications: applications
    }

    results =
      for group <- Applications.groups(jars, applications),
          do: analyze_application(group, input, context)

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

  @empty %{elements: [], links: [], enrichments: [], diagnostics: []}

  # An application and the JARs that only it bundles as one.
  defp analyze_application([artifact | _] = group, input, context) do
    elements = Enum.flat_map(group, &Map.get(context.by_source, &1.source, []))

    case Uses.find(elements, context.linked) do
      [] ->
        @empty

      uses ->
        read = &input.read.(&1, "artifact")
        applications = Map.get(context.applications, artifact.source, [])

        case Values.read_artifacts(group, read, context.limits, applications) do
          {:ok, values} ->
            known = Applications.known(group, elements)
            by_id = Map.merge(context.by_id, known)
            result = build(artifact, uses, values, by_id, input.links, interceptors(elements))
            own = elements |> Map.new(&{&1.id, &1}) |> Map.merge(known)
            Applications.settle(result, Applications.origins(result, group, own), own)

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

    %{}
    |> Link.join_places(Enum.map(same, &Map.get(&1.use, :found, %{})))
    |> then(
      &if Enum.all?(same, fn u -> u.use.heuristic end),
        do: Map.put(&1, "heuristic", true),
        else: &1
    )
    |> then(&if clients == [], do: &1, else: Map.put(&1, "clients", Enum.sort(clients)))
  end

  defp channel_key(name), do: SdmapSdk.Grpc.channel_key("grpc_spring", name)

  defp build(artifact, uses, values, by_id, existing, interceptors) do
    profiles = Values.profiles(values)
    servers = Values.namespaces(values)

    found =
      for use <- uses,
          {namespace, from} <- namespaces(use, values, profiles, servers),
          uniq: true,
          do: %{key: {namespace, use.rpc["address"]}, use: use, from: from}

    groups = found |> Enum.group_by(& &1.key) |> Enum.sort()

    operations =
      for {{namespace, address} = key, [first | _] = group} <- groups,
          into: %{},
          do:
            {key,
             SdmapSdk.Grpc.operation(
               artifact,
               namespace,
               address,
               first.use.rpc["streaming"],
               Enum.flat_map(group, & &1.from)
             )}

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

    carries =
      SdmapSdk.Grpc.carries_of_new(
        for({key, [first | _]} <- groups, do: {operations[key], first.use.rpc}),
        elements,
        all
      )

    {services, represents} = SdmapSdk.Grpc.services(artifact, links, all, existing)
    represented = SdmapSdk.Grpc.representatives(all, existing)

    names = client_names(uses, values)

    {setup, builds} =
      SdmapSdk.Grpc.setup(
        artifact,
        setup_things(uses, values, names) ++
          for(i <- interceptors, do: interceptor_thing(i, represented)),
        Map.merge(all, Map.new(services, &{&1.id, &1})),
        existing ++ represents
      )

    %{
      elements: elements ++ services ++ setup,
      links:
        links ++
          carries ++ represents ++ builds ++ intercepts(artifact, interceptors, uses, names, all),
      enrichments: [],
      diagnostics: []
    }
  end

  ## Interceptors

  # An interceptor stands for its bean (or class), or the bean method that
  # builds it.
  defp interceptor_thing(i, represented) do
    stands_for =
      if i.element.type == "unit",
        do: SdmapSdk.Grpc.representative(i.element, represented),
        else: i.element

    SdmapSdk.Grpc.interceptor("grpc_spring", i.id, i.name, i.side, [stands_for])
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
            from: SdmapSdk.Grpc.intercept_call(i.element, i.id, by_id),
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
            [SdmapSdk.Grpc.server("grpc_spring", port, Values.resolved_from("port", sources))]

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
        {:ok, address, sources} -> {address, Values.resolved_from("target", sources)}
        {:error, _} -> nil
      end
    end)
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
  @spec client_namespace(Values.t(), Values.profile(), String.t()) ::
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
          {Contract.grpc_namespace(address), Values.resolved_from("namespace", sources)}

        {:error, _} ->
          nil
      end
    end)
  end
end
