# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Analyzer do
  @moduledoc """
  Analyzer `spring`: adds what a Spring (Boot) application offers to the
  outside, and Spring's view of its classes, to the map of each artifact
  the `jar` analyzer found.

  It reads the Java elements of the map (classes, methods, annotations with
  their values) and, through `SdmapJavaArchive`, the files of the JAR below
  its classpath root (`BOOT-INF/classes/`, `WEB-INF/classes/`, or the JAR's
  root; an EAR has none, its files are in its modules). Nothing is
  executed.

  New elements, each a child of the artifact:

    * `operation` (technology `http`) for each HTTP method and path that
      a controller or a JAX-RS resource declares (see `SdmapSpring.Web` and
      `SdmapSpring.JaxRs`), with `exposes` links from the handler methods,
      and that Spring Data REST serves for an exported repository (see
      `SdmapSpring.DataRest`), with `exposes` links from the repository or
      its query method
    * `config_property` for each key defined in `application.properties`
      or `application-<profile>.properties`, or their YAML forms (`.yml`,
      `.yaml`, read by `SdmapSpringConfig.Yaml`), also under `config/`, or read
      by `@Value` or a `@ConfigurationProperties` class, or required from
      the environment. Only keys are recorded, never values; attributes
      `required` and `secret` say what the environment
      must give (see `SdmapSpring.Environment`)
    * `config_source` (technology `env`, `jvm_property`, `argument` or
      `file`) for each way in which the environment gives a required key,
      a file the application loads from outside the artifact, or a
      variable or property the code reads itself, with `requires` and
      `binds` links (see `SdmapSpring.Environment`)
    * `dataset` (technology `sql`) for each table created by a schema
      file (`schema.sql` or `schema-<platform>.sql`, in any folder),
      in the namespace of the application: for a module, of each
      application that bundles it (`SdmapSql.homes/2`), as a child of that
      application. A table that the `flyway` or `jpa` analyzer found gets
      the attribute `spring` with its `schema_files` instead
    * `template` for each file below `templates/`, each file below the
      folder of `spring.thymeleaf.prefix` (in any profile) with its
      `suffix`, and, in a WAR, each JSP of the web application (`.jsp`,
      `.jspx`, `.jspf`), whose view name comes from the view resolvers
      declared in Spring XML
    * `trigger` (technology `schedule`) for each schedule of a
      `@Scheduled` annotation, with `handles` links from its methods
    * `trigger` (technology `startup`) for the start of the application,
      with `handles` links from the methods of beans that Spring calls
      then (`SdmapSpring.Startup`)
    * `requests` links from a handler method that returns `forward:` to
      the operation that answers the path
    * `requests` links from a method that lets Spring Security
      authenticate to the methods of the beans that Spring Security asks
      (`SdmapSpring.Authentication`)
    * a `represents` link from each template to the `resource_file` of
      its file, which the `jar` analyzer records for every file of the
      artifact (`SdmapJar.Files`)
    * `reads_resource` links from methods to the resource files they read through
      Spring's `Resource` (`classpath:` locations, `ClassPathResource`,
      `getResources("classpath*:…")`), and `dataset` elements of the
      technology `file` with `reads` and `writes` links for `file:`
      locations and `FileSystemResource`; see `SdmapSpring.Resources`
    * `trigger` (technology `file`) for each folder that a Spring
      Integration file inbound adapter polls (Java DSL
      `Files.inboundAdapter`, `FileReadingMessageSource`, XML
      `int-file:inbound-channel-adapter`), with heuristic `handles` links
      from the code it starts; see `SdmapSpring.FileTriggers`

    * `channel` (technology `kafka`, `amqp` or `jms`) for each Kafka
      topic, RabbitMQ queue or JMS destination that a listener method
      names, with `listens` links from the listener methods, and for each
      Kafka topic a method sends to (`@SendTo`, `KafkaTemplate.send`,
      `sendDefault`), with `publishes` links (`heuristic: true` where
      the topic is a guess, and the source `lines` of the calls that
      send); see `SdmapSpring.Messaging`. Placeholders in
      channel names are resolved per profile; the namespace of a Kafka
      topic is its cluster, from `spring.kafka.bootstrap-servers`
    * `channel` (technology `spring_event`) for each Spring application
      event class that a method publishes (`publishEvent`,
      `multicastEvent`, the return value of an event listener, or the
      domain events of the aggregate that a Spring Data repository method
      saves or deletes; a method that publishes its parameter leaves that
      to its callers) or listens
      to (`@EventListener`, `@TransactionalEventListener`,
      `@ApplicationModuleListener`, `ApplicationListener`, also as a
      lambda or a method reference that a `@Bean` method returns, and
      heuristically `SmartApplicationListener` and
      `GenericApplicationListener`), as an element of the application in
      its namespace, for a module of each application that bundles it
      (`SdmapSql.homes/2`), with `publishes` links (`heuristic: true`
      where the class is a declared type or one of several, and the source
      `lines`) and `listens` links (`synchronous`, `phase`, `condition`);
      a listener also listens on the channels of the published subtypes of
      its event class (one of `ApplicationEvent` or of `Object` on every
      channel, one of `PayloadApplicationEvent` without a payload class on
      those of the payloads), and with `heuristic: true` on the channel of each
      class above it that is published as a declared type, also where
      another `jar` source of its application publishes. Warning
      `unresolved_event_type` for a `publishEvent` whose event class is
      not known (see `SdmapSpring.Events`). An event that Spring Modulith
      sends to Kafka or RabbitMQ also has a component of that setup as
      listener, which publishes to the topic (see `SdmapSpring.Externalized`)
    * `operation` (technology `http`) for each service, HTTP method and
      path that a Feign client requests (see `SdmapSpring.Clients`), with
      `requests` links from the client's methods; its namespace is the
      service if the client names it plainly
    * `operation` (technology `http`) for each request of an HTTP
      interface (`@HttpExchange`), a `RestTemplate`, a `RestClient` or a
      `WebClient` (see `SdmapSpring.HttpClients`), with `requests` links
      from the requesting methods (`heuristic: true` where
      the base URL is a guess, and the source `lines` of the calls that request);
      its namespace is the host of the URL; a request names the client
      bean it is made on (`clients`)
    * the setup of HTTP (`setup http`): a `client` for each `@Bean`
      method that builds a `RestTemplate`, `RestClient` or `WebClient`,
      and an `interceptor` for each class it registers, with `intercepts`
      links in the order registered (see `SdmapSpring.HttpClientSetup`)
    * the setup of Kafka (`setup kafka`): a `template` for each Kafka
      template and a `listener_factory` for each listener container
      factory, and an `interceptor` for what they
      register, with `intercepts` links to the templates (which Kafka
      `publishes` links name in `clients`) and to the listener methods
      the factories run (see `SdmapSpring.MessagingSetup`)

    * `reads`, `writes` and `requests` links of Spring Data repositories
      and Spring JDBC to the tables (`dataset`) and stored routines
      (`operation`, technology `sql`) of the map, with an `operation` for a
      routine the map does not know (see `SdmapSpring.Data`)
    * `operation` (technology `grpc`) for each gRPC method that a Spring
      gRPC service exposes or a Spring gRPC client requests (see
      `SdmapSpring.Grpc`), with `exposes` and `requests` links, unless the
      `grpc_java` analyzer already linked the method to it; and a gRPC
      service `component` per class with exposing methods, which
      represents the class's bean, or the class (`SdmapSdk.Grpc.services/4`);
      and the setup of gRPC that Spring gRPC builds (its server and
      channels, `SdmapSdk.Grpc.setup/4`)

  Contracts (`operation`, `channel`, `dataset`, `trigger`) carry the
  attribute `contract` of the specification (`SdmapSpec.Contract`); an
  operation that the artifact both serves and requests under the same
  namespace is one element. The namespace of the artifact's own HTTP
  operations is its application name (`spring.application.name`), and
  their paths start with the context path (`server.servlet.context-path`)
  and, for Spring MVC, the servlet path (`spring.mvc.servlet.path`), read
  with `SdmapSpringConfig.Values` by the specification's rules for
  configuration values: one operation per distinct name over the
  profiles, with the attribute `resolved_from`; no name, no namespace.
  A placeholder in an address that cannot be resolved stays as written,
  with the warning `unresolved_placeholder`. For a JAR that applications
  bundle, their configuration counts (`SdmapSpringConfig.Values.bundled/2`).
    * `component` for each class with a stereotype (a bean), other than
      custom stereotype annotations, with a
      `represents` link to the class; attributes `framework` (`spring`)
      and `stereotypes`. The bean of a Spring Data repository also
      runs, and where it can represents, the classes with the code of its
      fragments (`SdmapSpring.Fragments`)

  New links: `injects` from a class to the classes whose beans are
  injected into it, with the beans at each field (`SdmapJavaFlow.Injection`),
  `reads_config` from classes and methods to the keys they read, and
  `exposes` links of functional routes (see `SdmapSpring.Routes`) and
  `renders` from controller methods to templates whose view name appears
  as a string constant in the method (also in methods of beans that
  Spring XML declares as URL handlers). The latter are a guess
  (`heuristic: true`) unless the method returns that view (`SdmapSpring.Views`).

  Enrichments: Spring classes (stereotypes, Spring Data repositories) and
  their handler, scheduled and `@Bean` methods get the layer `spring` and
  an attribute `spring` with their `stereotypes` or `roles`. The artifact
  gets an attribute `spring` with the number of bundled Spring `libraries`
  and of Spring `classes`, if either is not zero.

  Warning `no_own_spring_beans`: the artifact bundles Spring, but none of
  its own classes is a bean other than the application class and it
  declares no endpoint. Its code is then probably in bundled libraries,
  which are not analyzed; the warning names those of the artifact's own
  Maven group.

  ## Options

  `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio`
  override the limits of `SdmapJavaArchive.Zip`.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapAspectJ.LoadTime

  alias SdmapJavaArchive.{
    Addresses,
    Applications,
    ClassFile,
    Containers,
    Descriptor,
    Others,
    Properties,
    Unreadable,
    Zip
  }

  alias SdmapJavaFlow.{Injection, Texts, Together, Undoing}
  alias SdmapReach.Returns
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Enrichment, Link, Options, Parallel}
  alias SdmapSpec.{Contract, PatternPairs}

  @path_variable "org.springframework.web.bind.annotation.PathVariable"
  @import_resource "org.springframework.context.annotation.ImportResource"
  @integers ~w(byte short int long java.lang.Byte java.lang.Short java.lang.Integer
               java.lang.Long java.math.BigInteger)
  @numbers ~w(float double java.lang.Float java.lang.Double java.math.BigDecimal)

  alias SdmapSpring.{
    AnnotationCode,
    Aop,
    Aspects,
    Authentication,
    Beans,
    Clients,
    CodeValues,
    Data,
    DataRest,
    Environment,
    EventPhases,
    Events,
    Externalized,
    FileTriggers,
    Fragments,
    Grpc,
    GrpcBeans,
    HandledErrors,
    HttpClients,
    HttpClientSetup,
    Java,
    JaxRs,
    Json,
    KafkaContainers,
    Libraries,
    Messaging,
    MessagingSetup,
    Proxied,
    Resources,
    Routes,
    Scans,
    SecurityRules,
    Startup,
    Transactions,
    Unsaved,
    ValidatedObjects,
    Views,
    War,
    Web,
    WebAspects,
    WebCallbacks,
    WebParts
  }

  alias SdmapSpringConfig, as: Config
  alias SdmapSpringConfig.{Http, Kafka}
  alias SdmapSpringConfig.Values, as: ConfigValues
  alias SdmapSpringConfig.Yaml

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)
  # The steps of building one artifact, for the progress of the analyzer:
  # one after each analysis, so that the bar moves with the work.
  @steps 29

  @containers %{
    "org.springframework.http.ResponseEntity" => %{"holds" => "one"},
    "org.springframework.http.HttpEntity" => %{"holds" => "one"}
  }
  @schema_file ~r{(?:\A|/)schema(?:-[A-Za-z0-9_]+)?\.sql\z}

  @impl true
  def type, do: "spring"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "artifact.containers",
      "artifact.spring",
      "binds",
      "calls.persists",
      "calls.transaction",
      "carries",
      "channel",
      "unit.spring",
      "unit.stored_as",
      "component",
      "config_property",
      "config_source",
      "dataset",
      "dataset.graph",
      "dataset.spring",
      "derives",
      "exposes",
      "handles",
      "implements",
      "injects",
      "intercepts",
      "listens",
      "maps:neo4j",
      "maps:sql",
      "function.errors",
      "function.errors_from",
      "function.result_used",
      "function.spring",
      "function.steps",
      "operation:grpc",
      "operation:http",
      "operation:neo4j",
      "operation:sql",
      "publishes",
      "reads",
      "reads_config",
      "reads_resource",
      "renders",
      "represents",
      "requests",
      "requires",
      "template",
      "trigger",
      "writes"
    ]

  @doc """
  Reads the tables (`dataset`) found so far, which it enriches instead
  of creating them again, the entities (`class.jpa`, `maps`) and what
  gRPC analysis recorded (`class.grpc`, `method.grpc`, `exposes`,
  `requests`).
  """
  @impl true
  def reads,
    do: [
      "artifact",
      "calls",
      "unit",
      "unit.grpc",
      "unit.jpa",
      "component",
      "data_type",
      "dataset",
      "exposes:grpc",
      "library",
      "maps",
      "function",
      "function.grpc",
      "operation:grpc",
      "operation:java",
      "operation:neo4j",
      "operation:sql",
      "namespace",
      "requests:grpc",
      "resource_file"
    ]

  @doc """
  Applies if the `jar` analyzer found Spring: an artifact with a Spring Boot
  version, a bundled Spring library, or a class annotated with an
  annotation from `org.springframework` or JAX-RS (`javax.ws.rs`,
  `jakarta.ws.rs`).
  """
  @impl true
  def applies?(input) do
    Enum.any?(input.elements, fn
      %{type: "artifact", attributes: %{"spring_boot_version" => v}} when is_binary(v) ->
        true

      %{type: "library"} = library ->
        spring_library?(library)

      %{type: "unit", attributes: %{"annotations" => annotations}} ->
        spring_annotation?(annotations)

      _ ->
        false
    end)
  end

  defp spring_annotation?(annotations) when is_list(annotations),
    do:
      Enum.any?(annotations, fn
        %{"type" => "org.springframework." <> _} -> true
        %{"type" => type} when is_binary(type) -> JaxRs.annotation?(type)
        _ -> false
      end)

  defp spring_annotation?(_), do: false

  @impl true
  def validate_options(options), do: Options.check(options, &option_error/2)

  defp option_error(key, value) when key in @limit_keys do
    if is_integer(value) and value > 0, do: [], else: [{"/" <> key, "must be a positive integer"}]
  end

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the spring analyzer"}]

  @impl true
  def analyze(input), do: Unreadable.analyze(input, &analyzed/1)

  defp analyzed(input) do
    limits = Zip.limits(input.options)
    {parts, input} = apart(input)

    case parts do
      [part] -> {:ok, analyze_part(part, input, limits)}
      _ -> {:ok, input |> each_part(parts, limits) |> joined()}
    end
  end

  defp each_part(input, parts, limits) do
    SdmapSdk.Analyzer.map_nested(
      input,
      parts,
      "applications",
      & &1.name,
      &analyze_part(&1, &2, limits)
    )
  end

  # What the analysis of one part gives, from an earlier build if nothing that it
  # depends on has changed.
  defp analyze_part(part, input, limits) do
    input = %{
      input
      | sources: part.sources,
        elements: in_order(input.elements, part.elements),
        links: in_order(input.links, part.links)
    }

    sources = for s <- input.sources, do: {s.id, s.items}

    input.keep.({sources, limits, input.elements, input.links}, fn ->
      Others.with_reader(input.elements, input.read, limits, &analyze(input, limits, &1))
    end)
  end

  # The applications of the map with what may run with each, and the input with only
  # what they have in common: the elements of other sources that this analyzer reads.
  # Elements and links have their places in the input with them.
  defp apart(input) do
    groups = running_together(input)
    part = for {group, n} <- Enum.with_index(groups), source <- group, into: %{}, do: {source, n}
    kinds = MapSet.new(reads(), &(&1 |> String.split([":", "."]) |> hd()))
    elements = placed(input.elements, &(part[&1.source] || (&1.type in kinds and :common)))
    of = for {n, all} <- elements, {_place, e} <- all, into: %{}, do: {e.id, n}
    links = placed(input.links, &part_of_link(of[&1.from], of[&1.to]))
    sources = Enum.group_by(input.sources, &part[&1.id])

    parts =
      for {[name | _], n} <- Enum.with_index(groups) do
        links = Map.get(links, n, [])
        %{name: name, sources: sources[n], elements: elements[n], links: links}
      end

    common = &Map.get(&1, :common, [])
    {parts, %{input | elements: common.(elements), links: common.(links)}}
  end

  # The sources of the JARs that may run together (`Together.groups/4`).
  defp running_together(input) do
    jars = for s <- input.sources, s.type == "jar", into: MapSet.new(), do: s.id
    artifacts = for %{type: "artifact"} = e <- input.elements, e.source in jars, do: e
    libraries = Enum.filter(input.elements, &(&1.type in ["artifact", "library"]))

    bundled =
      for {source, homes} <- SdmapSql.homes_by_source(artifacts, libraries),
          {home, _namespace} <- homes,
          home.source != source,
          do: {source, home.source}

    Together.groups(artifacts, bundled, input.elements, input.links)
  end

  # The items with their places, by what `part` says of each; without those of none.
  defp placed(items, part) do
    for({item, i} <- Enum.with_index(items), n = part.(item), do: {n, {i, item}})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp part_of_link(from, to) when nil in [from, to], do: nil
  defp part_of_link(:common, to), do: to
  defp part_of_link(from, _to), do: from

  # What is common and what is of one part, as it was in the input.
  defp in_order(common, own), do: for({_i, item} <- :lists.keymerge(1, common, own), do: item)

  # What the parts give, each thing once.
  defp joined(results) do
    {elements, _none} = results |> Enum.flat_map(& &1.elements) |> elements([])

    %Contribution{
      elements: elements,
      links: results |> Enum.flat_map(& &1.links) |> Enum.uniq_by(&Link.sort_key/1),
      enrichments: results |> Enum.flat_map(& &1.enrichments) |> one_per_known_table(),
      diagnostics: results |> Enum.flat_map(& &1.diagnostics) |> Enum.uniq()
    }
  end

  defp analyze(input, limits, others) do
    artifacts =
      for e <- input.elements, e.type == "artifact", into: %{}, do: {e.source, e}

    sources = input.sources
    ids = Enum.map(sources, & &1.id)
    base = Java.base(input.elements, ids)
    own = Map.take(artifacts, ids)
    applications = ConfigValues.applications(Map.values(own), input.elements, input.read, limits)
    groups = own |> Map.values() |> Applications.groups(applications)
    parts = Map.new(groups, &{hd(&1).source, &1})
    alone = for [_host | bundled] <- groups, a <- bundled, into: MapSet.new(), do: a.source
    applications = Map.reject(applications, fn {id, _hosts} -> id in alone end)
    code = &Map.get(parts, &1, [artifacts[&1]])
    hosts = host_switches(applications, &Java.of(base, code.(&1)))
    web_parts = WebParts.index(applications, &Java.view(base, code.(&1)))
    imported = imported_beans(ids, &Java.of(base, artifacts[&1]), input, limits)
    sources = Enum.reject(sources, &(&1.id in alone))

    results =
      SdmapSdk.Analyzer.map_nested(input, sources, "sources", & &1.id, &shared(&1, ids), fn
        source, input, shared ->
          step = &input.progress.(&1, @steps, "steps")
          step.(0)
          {own, further} = Enum.split_with(imported, &(elem(&1, 0) in sources_of(parts, source)))
          applications = Map.get(applications, source.id, [])

          java =
            %{
              Java.of(shared.base, parts[source.id])
              | switches: switches(applications, hosts),
                xml_aop: Enum.flat_map(own, &elem(&1, 1).aop)
            }
            |> with_xml_beans(Enum.flat_map(own, &elem(&1, 1).beans))
            |> with_xml_beans(Enum.flat_map(further, &elem(&1, 1).beans))

          archive = %{
            packaging: shared.packaging,
            applications: applications,
            others: others,
            web_parts: web_parts
          }

          analyze_artifacts(java, parts[source.id], input, limits, Map.put(archive, :step, step))
      end)

    {elements, additions} = results |> Enum.flat_map(& &1.elements) |> elements(input.elements)

    found = Enum.flat_map(results, & &1.links) ++ heard_across(results)
    calls = input.links ++ of_events(found, elements)

    {stored_links, unsettled, transactions} =
      stored(results, input, calls, elements, base, groups)

    diagnostics = Enum.flat_map(results, & &1.diagnostics)

    all_known? =
      not Enum.any?(diagnostics, &(&1.code == :unresolved_event_type)) and
        not Enum.any?(input.elements, &is_map_key(&1.attributes, "unread"))

    {links, unheard} = EventPhases.settled(found, input, base, transactions, all_known?)
    {unstored, stored_links} = Enum.split_with(stored_links, &(&1.type == "listens"))
    links = unstored(links, unstored)

    %Contribution{
      elements: elements,
      links: Enum.uniq_by(links ++ stored_links, &Link.sort_key/1),
      enrichments:
        one_per_known_table(Enum.flat_map(results, & &1.enrichments)) ++
          additions ++ containers(input.elements),
      diagnostics:
        Enum.uniq(
          diagnostics ++
            unheard ++
            unsettled ++
            Enum.flat_map(imported, &elem(&1, 1).diagnostics)
        )
    }
  end

  # The `links` with what `listeners` say of what they write (`persists`).
  defp unstored(links, listeners) do
    persists = Map.new(listeners, &{{&1.from, &1.to}, &1.attributes["persists"]})

    for %{type: type} = l <- links,
        do: if(type == "listens", do: Undoing.put(l, persists[{l.from, l.to}]), else: l)
  end

  # The links that publish an event of Spring in the application, or listen to one.
  defp of_events(links, elements) do
    channels =
      for %{type: "channel", attributes: %{"contract" => %{"technology" => "spring_event"}}} = e <-
            elements,
          into: MapSet.new(),
          do: e.id

    for %{type: type, to: to} = l when type in ["listens", "publishes"] <- links,
        to in channels,
        do: l
  end

  defp sources_of(parts, source), do: Enum.map(parts[source.id], & &1.source)

  # The accesses of all artifacts, with what depends on the transactions, which
  # reach over the artifacts: so this is done once, not for each of them.
  defp stored(results, input, calls, elements, base, applications) do
    # A JAR that cannot be read has none.
    read = for %{stored: stored} <- results, do: stored
    settings = for %{settings: s} <- read, one <- s, into: %{}, do: one
    started = for %{started: started} <- read, one <- started, into: %{}, do: one
    injected = for %{injected: i} <- read, one <- i, into: %{}, do: one
    in_code = Parallel.async(fn -> Transactions.in_code(input.elements) end)
    by_id = input.elements |> Map.new(&{&1.id, &1}) |> Returns.after_events(calls)
    links = Map.new(read, &{&1.source, &1.links})
    daos = Map.new(read, &{&1.source, &1.daos})

    groups =
      applications
      |> Enum.filter(&is_map_key(links, hd(&1).source))
      |> Java.together(input.elements)

    through =
      Parallel.async(fn ->
        all = elements ++ input.elements
        accesses = links |> Map.values() |> Enum.concat()
        Data.through_daos(base, groups, daos, all, input.links, accesses, injected)
      end)

    in_code = Parallel.await(in_code)

    changed =
      groups
      |> Parallel.stream(fn group ->
        java = %{Java.of(base, group) | by_id: by_id}

        transactions =
          Parallel.async(
            fn -> Transactions.new(java, calls, settings, in_code, started, injected) end,
            beside?(java)
          )

        changes =
          Unsaved.changes(java, Java.classes(java), input.links, settings, input.elements)

        transactions = Parallel.await(transactions)
        {unsaved, unsettled} = Unsaved.accesses(java, changes, transactions)
        {transactions, unsaved, unsettled}
      end)
      |> Enum.to_list()

    all = elements ++ input.elements

    found =
      for {group, {through, ambiguous}, {transactions, unsaved, unsettled}} <-
            Enum.zip([groups, Parallel.await(through), changed]) do
        writes = group |> Enum.flat_map(&Map.get(links, &1.source, [])) |> Data.join(through)
        {writes, unstored} = Transactions.unstored(transactions, writes, calls, all)
        {Data.join(writes, unsaved) ++ unstored, ambiguous ++ unsettled}
      end

    {Enum.flat_map(found, &elem(&1, 0)), Enum.flat_map(found, &elem(&1, 1)),
     Enum.map(changed, &elem(&1, 0))}
  end

  defp containers(elements) do
    for {id, containers} <- Enum.sort(Containers.by_artifact(elements, @containers)),
        do: Enrichment.new(id, attributes: %{"containers" => containers})
  end

  # What the sources have in common, once for all of them.
  defp shared(input, ids) do
    base = input.elements |> Java.base(ids) |> Java.described()
    callers = CodeValues.callers_of(input.links)

    %{
      base: %{
        base
        | java: %{base.java | callers: callers, all: Map.new(input.elements, &{&1.id, &1})}
      },
      packaging: Enum.filter(input.elements, &(&1.type in ["artifact", "library"]))
    }
  end

  # What each application that bundles a source switches on
  # (see `Aspects.switches/3`), by the id of the application.
  defp host_switches(applications, index) do
    for {host, files} <- applications |> Map.values() |> List.flatten() |> Enum.uniq(),
        into: %{} do
      java = index.(host)
      {host, Aspects.switches(java, Java.classes(java), ConfigValues.read(files))}
    end
  end

  # Of several applications, the first by id that switches it on.
  defp switches(applications, hosts) do
    for {host, _files} <- applications, reduce: %{} do
      acc -> Map.merge(acc, hosts[host], fn _switch, first, later -> first || later end)
    end
  end

  # The beans of the Spring XML files that the classes of each source name
  # with `@ImportResource` (`War.imported/5`), by the id of the source and
  # sorted by it. No source is read unless a class of the map has the
  # annotation.
  defp imported_beans(ids, index, input, limits) do
    if Enum.any?(input.elements, &imports_resource?/1) do
      for id <- Enum.sort(ids),
          found = imported(index.(id), input.read, limits),
          found != nil,
          do: {id, found}
    else
      []
    end
  end

  defp imports_resource?(%Element{type: "unit", attributes: %{"annotations" => annotations}})
       when is_list(annotations),
       do: Enum.any?(annotations, &(&1["type"] == @import_resource))

  defp imports_resource?(_element), do: false

  defp imported(java, read, limits) do
    loc = %{"source" => java.artifact.source, "item" => "artifact"}

    locations =
      for class <- Java.classes(java),
          a <- Java.find(java, Java.annotations(class), @import_resource),
          location <- Java.values(a, "value") ++ Java.values(a, "locations"),
          is_binary(location),
          uniq: true,
          do: String.trim(location)

    with [_ | _] <- locations,
         root when is_binary(root) <- Zip.classpath_root(java.artifact.attributes["layout"]),
         {:ok, bytes} <- read.(java.artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.open(bytes, limits, loc) do
      War.imported(bytes, entries, loc, locations, root)
    else
      _ -> nil
    end
  end

  # `java` with `beans` of Spring XML files behind those it has: by class,
  # and by id and name the class of the first bean by file and class.
  defp with_xml_beans(java, beans) do
    ids =
      for b <- Enum.sort_by(beans, &{&1.file, &1.class}),
          name <- List.wrap(b.id) ++ b.names,
          reduce: java.xml_ids do
        acc -> Map.put_new(acc, name, b.class)
      end

    by_class = Enum.group_by(beans, & &1.class)
    xml_beans = Map.merge(java.xml_beans, by_class, fn _class, a, b -> Enum.uniq(a ++ b) end)
    %{java | xml_beans: xml_beans, xml_ids: ids}
  end

  # Modules of one application, and the `neo4j` analyzer, may each know a
  # part of its graph database, and each module names the start of the
  # application, the channels of its events and the tables that its schema
  # files create.
  defp elements(all, known) do
    {starts, all} = Enum.split_with(all, &shared?/1)
    {graph, others} = Enum.split_with(all, &neo4j?/1)
    known = for e <- known, neo4j?(e), into: %{}, do: {e.id, e}
    {graph, enrichments} = SdmapCypher.Contracts.split(graph, known)
    others = others |> one_per_table() |> one_per_contract()
    {others ++ Enum.uniq_by(starts, & &1.id) ++ graph, enrichments}
  end

  # The schema files of several artifacts of one application may create
  # the same table: one dataset stays for it, that of the first schema
  # file, with the schema files of all.
  defp one_per_table(elements) do
    {tables, others} = Enum.split_with(elements, &schema_files?(&1, "sql"))

    merged =
      for {_id, same} <- tables |> Enum.group_by(& &1.id) |> Enum.sort() do
        [first | _] = Enum.sort_by(same, &{&1.attributes["sql"]["schema_file"], &1.attributes})
        put_in(first.attributes["sql"]["schema_files"], schema_files(same, "sql"))
      end

    others ++ merged
  end

  # Modules of one application may name the same table or routine in SQL: one
  # element stays, of what defines the table if any module does.
  defp one_per_contract(elements) do
    {named, others} =
      Enum.split_with(elements, &match?(%{"technology" => "sql"}, &1.attributes["contract"]))

    others ++
      (named
       |> Enum.sort_by(&{&1.id, &1.attributes["known_from"] != nil})
       |> Enum.dedup_by(& &1.id))
  end

  # And one enrichment for a table that another analyzer found.
  defp one_per_known_table(enrichments) do
    {tables, others} = Enum.split_with(enrichments, &schema_files?(&1, "spring"))

    merged =
      for {id, same} <- tables |> Enum.group_by(& &1.element) |> Enum.sort() do
        files = %{"schema_files" => schema_files(same, "spring")}
        Enrichment.new(id, attributes: %{"spring" => files})
      end

    others ++ merged
  end

  defp schema_files?(item, key), do: match?(%{"schema_files" => _}, item.attributes[key])

  defp schema_files(items, key),
    do: items |> Enum.flat_map(& &1.attributes[key]["schema_files"]) |> Enum.uniq() |> Enum.sort()

  defp neo4j?(%{attributes: %{"contract" => %{"technology" => "neo4j"}}}), do: true
  defp neo4j?(_element), do: false

  defp shared?(%{attributes: %{"contract" => %{"technology" => technology}}}),
    do: technology in ["startup", "spring_event"]

  defp shared?(_element), do: false

  # The listeners of one source hear what another source of their
  # application publishes: an event of their class or of a class below it,
  # and as a heuristic one published as a declared type above it.
  defp heard_across(results) do
    facts = for %{events: %{} = facts} <- results, do: facts

    published =
      for t <- facts,
          {namespace, channel, event, supers, open?, heard} <- t.published,
          by <- [
            Events.heard_by(supers),
            Events.typed(heard),
            if(open?, do: [{:below, event}], else: [])
          ],
          by <- by,
          do: {{namespace, by}, {t.source, channel, heard}}

    published = Enum.group_by(published, &elem(&1, 0), &elem(&1, 1))

    for s <- facts,
        namespace <- s.namespaces,
        {method, asking, attributes, above, takes} <- s.listeners,
        {channel, sure} <- heard(published, namespace, {asking, above, takes}, s.source) do
      Link.new("listens", method, channel, Map.merge(attributes, sure))
    end
  end

  # The channels of other sources that a listener hears, each once.
  defp heard(published, namespace, {asking, above, takes}, source) do
    for {asked, holds} <- [{Enum.map(above, &{:below, &1}), :possible}, {asking, :sure}],
        by <- asked,
        {from, channel, event} <- Map.get(published, {namespace, by}, []),
        from != source,
        hears = Events.hears(takes, event),
        holds == :possible or hears != :never,
        into: %{} do
      {channel, if(holds == :sure and hears == :sure, do: %{}, else: %{"heuristic" => true})}
    end
  end

  # The artifacts, the application first, whose classes `java` has as one. A bundled
  # JAR that cannot be read is left out.
  defp analyze_artifacts(java, artifacts, input, limits, archive) do
    case Enum.map(artifacts, &open(&1, input, limits)) do
      [{:ok, own} | bundled] ->
        problems = for {:error, d} <- bundled, do: d
        parts = [own | for({:ok, part} <- bundled, do: part)]
        by_source = Map.new(parts, &{&1.loc["source"], &1})
        context = %{links: input.links, elements: input.elements}
        by_id = Map.merge(java.by_id, Applications.known(artifacts, Map.values(java.by_id)))
        own = Map.merge(own, %{parts: parts, by_source: by_source, by_id: by_id})

        result =
          java
          |> build(archive |> Map.merge(own) |> Map.merge(context))
          |> settle(by_id, artifacts)

        %{result | diagnostics: problems ++ result.diagnostics}

      [{:error, d} | _] ->
        %{elements: [], links: [], enrichments: [], diagnostics: [d]}
    end
  end

  # What stands for the application as a whole (`SdmapSql.homes/2`).
  @application_wide ["sql", "neo4j", "startup", "spring_event"]

  # The result with its elements in the JARs that they come from.
  defp settle(result, by_id, artifacts) do
    origins = Applications.origins(result, artifacts, by_id, @application_wide)
    linked = fn links -> Enum.map(links, &Applications.link(&1, origins)) end

    result
    |> Applications.settle(origins, by_id)
    |> Map.update!(:stored, fn stored -> Map.update!(stored, :links, linked) end)
  end

  defp open(artifact, input, limits) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    with {:ok, bytes} <- input.read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.open(bytes, limits, loc) do
      prefix = Zip.classpath_root(artifact.attributes["layout"])

      {:ok,
       %{
         bytes: bytes,
         entries: entries,
         by_name: entries |> Enum.reverse() |> Map.new(&{&1.name, &1}),
         classes: class_entries(bytes, entries, prefix),
         prefix: prefix,
         loc: loc
       }
       |> with_files()}
    end
  end

  ## Building

  # Whether steps of an artifact run beside its others, in processes that copy the
  # map: for artifacts with at least an eighth of the classes, so eight at most.
  defp beside?(java), do: map_size(java.classes) * 8 >= map_size(java.types)

  defp build(java, archive) do
    {java, views, war_filters, war_warnings} = with_war(java, archive)
    {files, file_warnings} = files(archive.parts)
    own_values = files |> ConfigValues.used(archive.applications) |> ConfigValues.read()
    values = ConfigValues.bundled(files, archive.applications)
    views = views ++ thymeleaf_views(values)

    templates =
      for f <- files,
          template?(f, views),
          {:ok, content} <- [read_entry(part(archive, f.source), f.entry)],
          do: template(java, %{f | content: content}, views)

    # The `jar` analyzer records every file as a resource file; a template
    # represents its file. The resource files here only name those that
    # code reads.
    resources = for f <- files, not template?(f, views), do: resource(java, f)
    template_files = template_files(java, templates)
    java = %{java | absent: absent(java, files)}
    archive.step.(1)

    homes = SdmapSql.homes(java.artifact, archive.packaging)
    {tables, table_warnings} = tables(files, homes)
    found = for e <- archive.elements, e.type == "dataset", into: MapSet.new(), do: e.id
    {known_tables, tables} = Enum.split_with(tables, &MapSet.member?(found, &1.id))
    archive.step.(2)

    classes = Java.classes(java)
    proxied = Proxied.find(java, classes)
    java = %{java | conditional: proxied.conditional}
    injects = Injection.injects(java, classes, &(Beans.stereotypes(java, &1) != []))
    injected = Injection.in_fields(java, injects)

    # The longest steps depend only on what is known by now, so they run
    # beside the others; each result is taken where the step used to run.
    data_task =
      Parallel.async(
        fn ->
          Data.analyze(
            java,
            classes,
            tables,
            archive.links,
            java
            |> CodeValues.context(&class_bytes(archive, &1), injected)
            |> CodeValues.settled(values),
            archive.elements,
            named_queries_file(archive)
          )
        end,
        beside?(java)
      )

    clients_task =
      Parallel.async(
        fn ->
          read = &class_bytes(archive, &1)
          HttpClients.requests(java, classes, read, values, injected)
        end,
        beside?(java)
      )

    {routes, route_warnings} = routes(java, archive, classes)
    served = endpoints(java, classes, routes, deployments(values))
    endpoints = Enum.map(served, fn {element, links, _info} -> {element, links} end)
    archive.step.(3)
    {jobs, job_links} = jobs(java, classes)
    called = AnnotationCode.context(java, proxied, &class_bytes(archive, &1))

    events_task =
      Parallel.async(fn -> events(java, classes, archive, called, values) end, beside?(java))

    aop_task =
      Parallel.async(
        fn -> Aop.analyze(java, classes, proxied, &class_bytes(archive, &1), files, values) end,
        beside?(java)
      )

    around_task =
      Parallel.async(
        fn ->
          {Authentication.links(java, classes, archive.elements, archive.links),
           AnnotationCode.around_tasks(called, classes)}
        end,
        beside?(java)
      )

    startup = Startup.analyze(java, classes, proxied, homes)
    archive.step.(4)
    archive.step.(5)
    {components, represents} = components(java, classes)

    grpc_task =
      Parallel.async(
        fn ->
          grpc(java, classes, values, archive, Map.new(components, &{&1.id, &1}), represents)
        end,
        beside?(java)
      )

    archive.step.(6)

    receivers = MessagingSetup.send_receivers(java, classes, &class_bytes(archive, &1))
    archive.step.(7)

    {kafka_templates, unresolved_templates} =
      MessagingSetup.templates(java, classes, &class_bytes(archive, &1), values, receivers != %{})

    archive.step.(8)

    {factories, unresolved_factories} =
      MessagingSetup.factories(java, classes, &class_bytes(archive, &1))

    archive.step.(9)

    {rabbit_factories, unresolved_rabbit} =
      MessagingSetup.rabbit_factories(java, classes, &class_bytes(archive, &1))

    archive.step.(10)

    {rabbit_templates, unresolved_rabbit_templates} =
      MessagingSetup.rabbit_templates(java, classes, &class_bytes(archive, &1))

    archive.step.(11)

    code = CodeValues.context(java, &class_bytes(archive, &1), injected)
    annotated = Messaging.listeners(java, classes)
    listeners = annotated ++ KafkaContainers.listeners(java, classes, code)

    around =
      KafkaContainers.around(
        java,
        classes,
        annotated,
        code,
        Java.library_version(java, "spring-kafka")
      )

    {events, event_links, event_warnings, event_facts, leaving} = Parallel.await(events_task)

    {unresolved_sends, senders} =
      senders(java, classes, annotated, code, kafka_templates, around)

    senders =
      senders ++
        for(%{system: "kafka", target: to} = e when is_binary(to) <- leaving, do: sent(e))

    {channels, listens, channel_problems} =
      channels(
        java,
        listeners,
        classes,
        values,
        senders,
        publish_templates(
          java,
          [{"kafka", kafka_templates}, {"rabbitmq", rabbit_templates}],
          receivers,
          senders
        )
      )

    archive.step.(12)

    archive.step.(13)

    {clients, client_problems, unresolved_urls} = Parallel.await(clients_task)

    archive.step.(14)

    {bean_clients, unresolved_interceptors} =
      HttpClientSetup.clients(java, classes, &class_bytes(archive, &1))

    archive.step.(15)

    {feign_clients, unresolved_feign} =
      HttpClientSetup.feign_clients(java, classes, &class_bytes(archive, &1), values)

    archive.step.(16)

    http_clients = bean_clients ++ feign_clients

    clients = Enum.map(clients, &with_clients(&1, java, http_clients))
    handlers = for {_, links} <- endpoints, l <- links, into: MapSet.new(), do: l.from

    {web_parts, unsure} = web_parts(java, archive, served)
    with_parts = %{java | conditional: MapSet.union(java.conditional, unsure)}
    operations = Enum.map(served, &elem(&1, 2))

    security_task =
      Parallel.async(
        fn -> SecurityRules.analyze(java, classes, &class_bytes(archive, &1), operations) end,
        beside?(java)
      )

    web_aspects_task =
      Parallel.async(
        fn ->
          read = &class_bytes(archive, &1)
          WebAspects.analyze(with_parts, classes, web_parts, read, operations, war_filters)
        end,
        beside?(java)
      )

    facts = Views.facts(java, classes ++ web_parts, handlers, &class_bytes(archive, &1))
    {forwarded, forwards} = forwards(java, served, facts)
    {renders, render_warnings} = renders(java, archive, classes, templates, facts)

    file_access = Resources.analyze(java, classes, code, resources, values)
    archive.step.(17)
    file_triggers = FileTriggers.analyze(java, classes, code, files, values)
    archive.step.(18)

    {remotes, requests} = remotes(java, classes, clients, feign_clients)
    problems = client_problems ++ channel_problems
    unresolved = for {class, text, {:unresolved, _}} <- problems, uniq: true, do: {class, text}

    environment =
      Environment.requirements(
        java,
        classes,
        {values, own_values},
        unresolved,
        &class_bytes(archive, &1)
      )

    {properties, config_links} = config(java, classes, files, environment)

    {sources, source_links} =
      Environment.contracts(java, environment, values, Map.new(properties, &{&1.key, &1}))

    archive.step.(19)

    security = Parallel.await(security_task)

    archive.step.(20)

    aop = Parallel.await(aop_task)
    archive.step.(21)
    extra = security.targets ++ aop.transactions
    aspects = Aspects.analyze(java, classes, proxied, called, values, extra)

    started =
      started(served, job_links ++ startup.links, open_in_view?(java, classes, values))

    settings = Transactions.settings(java, aspects.links)

    archive.step.(22)

    web_aspects = Parallel.await(web_aspects_task)

    controllers = Enum.filter(classes, &Web.controller?(java, &1))
    servlet = if WebAspects.reactive?(java), do: [], else: controllers

    callbacks = WebCallbacks.links(called, java, classes, operations, servlet)
    {written, deep} = Json.links(called, java, controllers)
    web_aspects = %{web_aspects | links: web_aspects.links ++ callbacks ++ written}

    {validations, aspect_links} =
      ValidatedObjects.complete(
        java,
        aspects.links ++ web_aspects.links,
        Enum.uniq(aspects.objects ++ web_aspects.objects)
      )

    archive.step.(23)

    {data, daos} = Parallel.await(data_task)

    archive.step.(24)

    {grpc_elements, grpc_links} = Parallel.await(grpc_task)

    archive.step.(25)

    # Each setup sees the components of those before it, so that the
    # shared setup components are created once.
    {http_elements, http_links} =
      http_setup(
        java,
        http_clients,
        Map.new(components ++ grpc_elements, &{&1.id, &1}),
        archive.links ++ represents
      )

    archive.step.(26)

    {kafka_elements, kafka_links} =
      messaging_setup(
        java,
        classes,
        {"kafka", {"kafka", "Kafka"}},
        {kafka_templates, factories, Enum.filter(leaving, &(&1.system == "kafka"))},
        Map.new(components ++ grpc_elements ++ http_elements, &{&1.id, &1}),
        archive.links ++ represents
      )

    archive.step.(27)

    {amqp_elements, amqp_links} =
      messaging_setup(
        java,
        classes,
        {"rabbitmq", {"amqp", "AMQP"}},
        {rabbit_templates, rabbit_factories, Enum.filter(leaving, &(&1.system == "rabbitmq"))},
        Map.new(components ++ grpc_elements ++ http_elements ++ kafka_elements, &{&1.id, &1}),
        archive.links ++ represents
      )

    archive.step.(28)
    {asking, around_tasks} = Parallel.await(around_task)

    result = %{
      events: event_facts,
      stored: %{
        source: java.artifact.source,
        settings: settings,
        started: started,
        injected: injected,
        links: data.links,
        daos: daos
      },
      elements:
        templates ++
          tables ++
          merge_contracts(Enum.map(endpoints, &elem(&1, 0)) ++ remotes ++ forwarded) ++
          jobs ++
          startup.elements ++
          properties ++
          components ++
          channels ++
          events ++
          sources ++
          data.elements ++
          grpc_elements ++
          http_elements ++
          kafka_elements ++
          amqp_elements ++
          file_access.elements ++
          file_triggers.elements ++
          Enum.uniq_by(aspects.elements ++ validations, & &1.id),
      links:
        Enum.flat_map(endpoints, &elem(&1, 1)) ++
          with_beans(job_links ++ startup.links ++ listens ++ file_triggers.links, java) ++
          asking ++
          config_links ++
          injects ++
          renders ++
          template_files ++
          Fragments.links(java, components, represents, archive.links) ++
          event_links ++
          requests ++
          forwards ++
          source_links ++
          grpc_links ++
          http_links ++
          kafka_links ++
          around(java, called, around) ++
          around_tasks ++
          amqp_links ++
          file_access.links ++
          aop.links ++ aspect_links,
      enrichments:
        enrichments(java, classes, handlers, facts, requests, listens ++ event_links) ++
          summary_enrichments(java, classes) ++
          HandledErrors.enrichments(java, classes, web_aspects.links) ++
          subscribed(java, classes, handlers, event_links) ++
          Enum.map(known_tables, &table_enrichment/1) ++
          data.enrichments ++
          aop.enrichments ++ Aop.steps(java, AnnotationCode.runs_task(called)),
      diagnostics:
        file_warnings ++
          table_warnings ++
          render_warnings ++
          route_warnings ++
          summary_warnings(java, classes, endpoints) ++
          config_warnings(files) ++
          placeholder_warnings(java, problems) ++
          url_warnings(java, unresolved_urls) ++
          channel_warnings(java, unresolved_sends) ++
          listener_warnings(java, listeners, values) ++
          interceptor_warnings(
            java,
            unresolved_interceptors ++
              unresolved_feign ++
              unresolved_templates ++
              unresolved_factories ++
              unresolved_rabbit ++ unresolved_rabbit_templates
          ) ++
          event_warnings ++
          war_warnings ++
          data.diagnostics ++
          aspects.diagnostics ++
          aop.diagnostics ++
          security.diagnostics ++ web_aspects.diagnostics ++ deep
    }

    archive.step.(29)
    by_id = Map.merge(java.by_id, Map.new(result.elements, &{&1.id, &1}))
    flow = SdmapJavaFlow.context(java, java.callers)
    carries = SdmapSpring.Carries.links(java, flow, result.links, by_id)
    %{result | links: result.links ++ carries}
  end

  # A WAR's servlet prefix and XML beans, from web.xml and the Spring XML
  # files it names, in front of the beans that `java` has.
  defp with_war(java, %{prefix: "WEB-INF/classes/"} = archive) do
    war = War.read(archive.bytes, archive.entries, archive.loc)

    own = with_xml_beans(%{java | xml_beans: %{}, xml_ids: %{}}, war.beans)

    java = %{
      java
      | xml_beans: Map.merge(own.xml_beans, java.xml_beans, fn _c, a, b -> Enum.uniq(a ++ b) end),
        xml_ids: Map.merge(java.xml_ids, own.xml_ids),
        xml_aop: Enum.uniq(war.aop ++ java.xml_aop),
        prefix: war.prefix
    }

    {java, war.views, war.filters, war.diagnostics}
  end

  defp with_war(java, _archive), do: {java, [], [], []}

  ## What the artifact shows of Spring

  @max_candidates 10

  # Spring libraries bundled with the artifact: Maven group
  # `org.springframework` or below, or, without coordinates, a file name
  # starting with `spring-`.
  defp spring_libraries(java) do
    for e <- Map.values(java.by_id),
        e.type == "library",
        e.parent == java.artifacts[e.source].id,
        e.attributes["bundled"] != false,
        spring_library?(e),
        do: e
  end

  defp spring_library?(%{attributes: %{"group" => group}}),
    do: group == "org.springframework" or String.starts_with?(group, "org.springframework.")

  defp spring_library?(library),
    do:
      library.attributes
      |> Map.get("path", "")
      |> Path.basename()
      |> String.starts_with?("spring-")

  defp summary_enrichments(java, classes) do
    of_spring =
      classes
      |> Enum.filter(&(Beans.stereotypes(java, &1) != []))
      |> Enum.frequencies_by(& &1.source)

    libraries = java |> spring_libraries() |> Enum.frequencies_by(& &1.source)

    for {source, artifact} <- Enum.sort(java.artifacts),
        summary = %{
          "libraries" => Map.get(libraries, source, 0),
          "classes" => Map.get(of_spring, source, 0)
        },
        summary != %{"libraries" => 0, "classes" => 0},
        do: Enrichment.new(artifact.id, attributes: %{"spring" => summary})
  end

  # Spring is bundled, but none of the artifact's own classes is a bean
  # other than the application class, and it declares no endpoint: its code
  # is most likely in bundled libraries, which are not analyzed.
  defp summary_warnings(java, classes, endpoints) do
    own_beans? =
      Enum.any?(classes, fn c -> Beans.stereotypes(java, c) -- ["application"] != [] end)

    spring = spring_libraries(java)

    if spring == [] or own_beans? or endpoints != [] do
      []
    else
      [
        Diagnostic.warning(
          :no_own_spring_beans,
          no_beans_message(length(spring), candidates(java)),
          %{"source" => java.artifact.source, "item" => "artifact"}
        )
      ]
    end
  end

  # Bundled libraries of the artifact's own Maven group, by key.
  defp candidates(java) do
    case java.artifact.attributes["group"] do
      nil ->
        []

      group ->
        for e <- Map.values(java.by_id),
            e.type == "library",
            e.parent == java.artifact.id,
            e.attributes["bundled"] != false,
            e.attributes["group"] == group,
            do: e
    end
    |> Enum.sort_by(& &1.key)
    |> Enum.map(& &1.name)
  end

  defp no_beans_message(count, candidates) do
    base =
      "the artifact bundles #{count} Spring libraries, but none of its own classes is a " <>
        "Spring bean other than the application class; its code is probably in bundled " <>
        "libraries, which are not analyzed"

    case candidates do
      [] ->
        base

      list ->
        {shown, rest} = Enum.split(list, @max_candidates)
        more = if rest == [], do: "", else: " and #{length(rest)} more"
        base <> " (of its own group: " <> Enum.join(shown, ", ") <> more <> ")"
    end
  end

  # The files below the classpath root, without class files and Maven
  # metadata, each with its path relative to the root and its content. In
  # a WAR also the files of the web application outside `WEB-INF/classes/`
  # and `WEB-INF/lib/`, with `/` and their path in the WAR.
  # Of several JARs, the first on the classpath has a file; only what is in
  # `META-INF/` is read from each.
  defp files(parts) do
    first = fn
      %{path: "META-INF/" <> _} = f -> {f.path, f.source}
      f -> f.path
    end

    {parts |> Enum.flat_map(& &1.files) |> Enum.uniq_by(first),
     Enum.flat_map(parts, & &1.skipped)}
  end

  # Only the files of these kinds are read. The others count by their name.
  @read ~w(.factories .imports .properties .sql .xml .yaml .yml)

  defp with_files(part) do
    found =
      for e <- part.entries, path = file_path(e.name, part.prefix), path != nil do
        file = %{path: path, entry: e.name, content: nil, source: part.loc["source"]}

        case Path.extname(path) in @read and Zip.read(part.bytes, e) do
          false ->
            {:ok, file}

          {:ok, content} ->
            {:ok, %{file | content: content}}

          {:error, reason} ->
            {:error, warning(:skipped_entry, "skipped an entry: #{reason}", part, e.name)}
        end
      end

    Map.merge(part, %{
      files: for({:ok, f} <- found, do: f),
      skipped: for({:error, d} <- found, do: d)
    })
  end

  # The classes of the bundled JARs that the application does not surely find
  # (`SdmapSpring.Scans`). Unless it scans in its code it may do so in XML files,
  # which is not read, and nothing is known of any class.
  defp absent(java, files) do
    {own, bundled} =
      java |> Java.classes() |> Enum.split_with(&(&1.source == java.artifact.source))

    declarations = Scans.declarations(java, own)

    if bundled == [] or java.xml_beans != %{} or Enum.all?(declarations, &(&1.packages == [])) do
      MapSet.new()
    else
      configured = %{key: "", packages: [], imports: auto_configurations(files)}
      reach = Scans.reach([configured | declarations], Scans.declarations(java, bundled))
      for class <- bundled, not Scans.there?(reach, class.key), into: MapSet.new(), do: class.key
    end
  end

  @auto_configuration "org.springframework.boot.autoconfigure.AutoConfiguration.imports"
  @enable "org.springframework.boot.autoconfigure.EnableAutoConfiguration"

  # The classes that the starters among the JARs name for Spring Boot to import.
  defp auto_configurations(files) do
    Enum.flat_map(files, fn
      %{path: "META-INF/spring/" <> @auto_configuration, content: content} ->
        for line <- String.split(content, "\n"),
            [name | _] = String.split(line, "#"),
            name = String.trim(name),
            name != "",
            do: name

      %{path: "META-INF/spring.factories", content: content} ->
        for {@enable, names} <- Properties.entries(content),
            do: names |> String.split(",") |> Enum.map(&String.trim/1)

      _file ->
        []
    end)
    |> List.flatten()
  end

  # An EAR holds its files in its modules.
  defp file_path(_name, nil), do: nil

  defp file_path(name, prefix) do
    # AspectJ finds its file at the root of the archive too.
    Zip.file_path(name, prefix) || if(LoadTime.file?(name), do: name)
  end

  defp warning(code, message, archive, entry),
    do: Diagnostic.warning(code, message, Map.put(archive.loc, "entry", entry))

  defp file_attributes(f) do
    compact(%{
      "path" => f.entry,
      "size" => byte_size(f.content),
      "sha256" => SdmapSpec.Id.digest(f.content),
      "media_type" => SdmapFiles.media_type(f.path)
    })
  end

  @jsp [".jsp", ".jspx", ".jspf"]

  defp template?(f, views) do
    String.starts_with?(f.path, "templates/") or
      (String.starts_with?(f.path, "/") and String.downcase(Path.extname(f.path)) in @jsp) or
      Enum.any?(views, &(&1[:thymeleaf] == true and view_of(f.path, &1) != nil))
  end

  # The folders and suffixes of Thymeleaf's templates other than
  # `templates/`, from `spring.thymeleaf.prefix` and `.suffix` in any
  # profile; a prefix outside the artifact (`file:`, a URL) has none here.
  defp thymeleaf_views(values) do
    suffixes =
      case ConfigValues.value(values, "spring.thymeleaf.suffix") do
        [] -> [".html"]
        candidates -> Enum.map(candidates, &String.trim(&1.value))
      end

    for c <- ConfigValues.value(values, "spring.thymeleaf.prefix"),
        prefix = c.value |> String.trim() |> String.replace(~r/\Aclasspath\*?:/, ""),
        not String.contains?(prefix, [":", ".."]),
        prefix = String.trim_leading(prefix, "/"),
        prefix not in ["", "templates/"],
        suffix <- suffixes,
        uniq: true,
        do: %{prefix: prefix, suffix: suffix, thymeleaf: true}
  end

  defp template(java, f, views) do
    view = view_name(f.path, views)

    Element.new("template", f.source, f.path,
      name: view || f.path,
      parent: java.artifacts[f.source].id,
      layers: ["templates"],
      attributes: compact(Map.put(file_attributes(f), "view_name", view))
    )
  end

  # Below `templates/` the path without folder and extension; a JSP's
  # view name comes from the first view resolver whose prefix and suffix
  # it has.
  defp view_name("templates/" <> path, _views), do: Path.rootname(path)

  defp view_name(path, views), do: Enum.find_value(views, &view_of(path, &1))

  # A JSP resolver's prefix is a path in the WAR, Thymeleaf's one below
  # the classpath root.
  defp view_of(path, %{prefix: prefix, suffix: suffix} = view) do
    prefix =
      if view[:thymeleaf] == true, do: prefix, else: "/" <> String.trim_leading(prefix, "/")

    if String.starts_with?(path, prefix) and String.ends_with?(path, suffix) and
         byte_size(path) > byte_size(prefix) + byte_size(suffix) do
      binary_part(
        path,
        byte_size(prefix),
        byte_size(path) - byte_size(prefix) - byte_size(suffix)
      )
    end
  end

  # Each template represents the resource file it is read from, which the
  # `jar` analyzer recorded with the same key.
  defp template_files(java, templates) do
    for t <- templates,
        file = Element.new("resource_file", t.source, t.key).id,
        Map.has_key?(java.by_id, file),
        do: Link.new("represents", t.id, file)
  end

  defp resource(java, f) do
    Element.new("resource_file", f.source, f.path,
      name: f.path,
      parent: java.artifacts[f.source].id,
      layers: ["resources"]
    )
  end

  ## Database tables

  # The tables of a module belong to the applications that bundle it
  # (`SdmapSql.homes/2`), as the tables of its entities do.
  defp tables(files, homes) do
    found =
      for f <- files, Regex.match?(@schema_file, f.path), table <- SdmapSql.tables(f.content) do
        qualified = if table.schema, do: table.schema <> "." <> table.name, else: table.name
        {f, qualified, table}
      end

    # The same table created twice in one file keeps its first definition.
    {unique, dups} =
      found
      |> Enum.group_by(fn {f, q, _} -> {f.path, q} end)
      |> Enum.sort()
      |> Enum.map(fn {_, [first | rest]} -> {first, rest} end)
      |> Enum.unzip()

    warnings =
      for {f, q, _} <- List.flatten(dups) do
        Diagnostic.warning(:duplicate_table, "the table #{q} is created more than once", %{
          "source" => f.source,
          "item" => "artifact",
          "entry" => f.entry
        })
      end

    # One dataset per table: schema files for several platforms
    # (`schema-h2.sql`, `schema-mysql.sql`) create the same table, and the
    # first of them by path describes it.
    elements =
      for {address, defs} <-
            unique |> Enum.group_by(fn {_f, q, _t} -> String.downcase(q) end) |> Enum.sort(),
          home <- homes,
          do: table(home, address, Enum.sort_by(defs, &elem(&1, 0).path))

    {elements, Enum.uniq(warnings)}
  end

  defp table({home, ns}, address, [{f, _q, t} | _] = defs) do
    Element.new("dataset", home.source, Contract.key("sql", ns, address),
      name: t.name,
      parent: home.id,
      layers: ["database"],
      attributes: %{
        "contract" => Contract.attribute("data", "sql", ns, address),
        "shape" => "table",
        "sql" =>
          compact(%{
            "schema_files" => defs |> Enum.map(&elem(&1, 0).entry) |> Enum.uniq() |> Enum.sort(),
            "schema_file" => f.entry,
            "schema" => t.schema,
            "columns" => Enum.map(t.columns, &%{"name" => &1.name, "type" => &1.type}),
            "primary_key" => t.primary_key,
            "references" => t.references
          })
      }
    )
  end

  # A table that another analyzer (such as `flyway`) already found keeps
  # its element; the schema files that create it are added.
  defp table_enrichment(table),
    do:
      Enrichment.new(table.id,
        attributes: %{"spring" => %{"schema_files" => table.attributes["sql"]["schema_files"]}}
      )

  # Whether JPA keeps what it loaded until the end of an HTTP request, as Spring
  # Boot sets it up for Spring MVC unless the configuration says no.
  defp open_in_view?(java, classes, values) do
    WebAspects.boot?(java, classes) and not WebAspects.reactive?(java) and
      not match?(
        [%{value: "false", profile: "default"}],
        ConfigValues.value(values, "spring.jpa.open-in-view")
      )
  end

  # What Spring runs where no transaction can be open: the code for a request, for which JPA
  # may keep a session, for a schedule and for the start of the application.
  defp started(served, triggers, open_in_view?) do
    for {_, _, %{mvc?: mvc?, handlers: handlers}} <- served,
        handler <- handlers,
        into: Map.new(triggers, &{&1.from, :outside}),
        do: {handler.id, if(mvc? and open_in_view?, do: :request, else: :outside)}
  end

  ## Endpoints

  # Endpoints of request mappings, and of functional routes, whose
  # `exposes` links may be heuristic; for each deployment. Each with what
  # `SdmapSpring.WebAspects` needs to know of how it is served.
  defp endpoints(java, classes, routes, deployments) do
    rest? = DataRest.applies?(java, classes, spring_libraries(java))
    Enum.flat_map(deployments, &deployed_endpoints(java, classes, routes, &1, rest?))
  end

  defp deployed_endpoints(java, classes, routes, deployment, rest?) do
    java = %{java | prefix: Http.join(java.prefix, deployment.servlet_path)}
    dispatcher = java.prefix

    mapped =
      for ep <- Web.endpoints(java, classes), into: %{} do
        {{ep.http_method, ep.path}, {ep, Enum.map(ep.handlers, &{&1, on_beans(ep.beans[&1.id])})}}
      end

    # Spring Data REST's endpoints, served by Spring MVC.
    rest = if rest?, do: DataRest.endpoints(java, classes, deployment.rest_path), else: []
    mapped = Enum.reduce(rest, mapped, &add_rest_endpoint(&1, &2, java.prefix))

    routed =
      for {http, path, handler, sure?} <- routes,
          reduce: mapped do
        acc ->
          path = Http.join(java.prefix, path)
          ep = %{http_method: http, path: path, produces: [], consumes: []}

          handler = {handler, heuristic_attribute(not sure?)}

          Map.update(acc, {http, path}, {ep, [handler]}, fn {ep, hs} ->
            {ep, hs ++ [handler]}
          end)
      end

    routed
    |> Enum.sort_by(fn {{http, path}, _} -> {path, http} end)
    |> Enum.map(fn {_, {ep, handlers}} ->
      path = ep.path
      ep = %{ep | path: Http.join(deployment.context_path, ep.path)}
      {element, links} = endpoint(java, ep, handlers, served_by(deployment, ep))
      methods = Enum.map(handlers, &elem(&1, 0))

      info = %{
        operation: element,
        path: path,
        context_path: deployment.context_path,
        dispatcher: dispatcher,
        handlers: methods,
        mvc?: Enum.any?(methods, &(not jax_rs?(java, &1)))
      }

      {element, links, info}
    end)
  end

  # The deployment of an endpoint, with where Spring Data REST's base path
  # came from for its endpoints.
  defp served_by(deployment, %{rest: true}),
    do: %{deployment | resolved_from: deployment.resolved_from ++ deployment.rest_from}

  defp served_by(deployment, _ep), do: deployment

  defp add_rest_endpoint({http, path, handler}, acc, prefix) do
    path = Http.join(prefix, path)
    ep = %{http_method: http, path: path, produces: [], consumes: [], rest: true}

    Map.update(acc, {http, path}, {ep, [{handler, %{}}]}, fn {ep, hs} ->
      {ep, hs ++ [{handler, %{}}]}
    end)
  end

  defp jax_rs?(java, method) do
    class = java.by_id[method.parent]

    Enum.any?(Java.annotations(method) ++ if(class, do: Java.annotations(class), else: []), fn
      %{"type" => type} when is_binary(type) -> JaxRs.annotation?(type)
      _ -> false
    end)
  end

  # How the artifact is deployed, for each profile: the namespace of its
  # own endpoints, its application name (`spring.application.name`); the
  # servlet context path (`server.servlet.context-path`) before all of
  # its paths, and the path of Spring MVC's dispatcher servlet
  # (`spring.mvc.servlet.path`) before the paths of Spring MVC; with
  # where they came from. One per distinct deployment, `default` first.
  defp deployments(values) do
    for profile <- ConfigValues.profiles(values) do
      {namespace, ns_sources} = ConfigValues.namespace(values, profile)

      {context, context_sources} =
        profile_value(values, profile, "${server.servlet.context-path:}")

      {servlet, servlet_sources} = profile_value(values, profile, "${spring.mvc.servlet.path:}")
      {rest, rest_sources} = profile_value(values, profile, "${spring.data.rest.base-path:}")

      %{
        namespace: namespace,
        context_path: context || "",
        servlet_path: servlet || "",
        rest_path: rest || "",
        resolved_from:
          ConfigValues.resolved_from("namespace", ns_sources) ++
            ConfigValues.resolved_from("address", context_sources ++ servlet_sources),
        rest_from: ConfigValues.resolved_from("address", rest_sources)
      }
    end
    |> Enum.uniq_by(&{&1.namespace, &1.context_path, &1.servlet_path, &1.rest_path})
  end

  defp profile_value(values, profile, text) do
    case ConfigValues.resolve_profile(values, profile, text) do
      {:ok, value, sources} -> {String.trim(value), sources}
      {:error, _} -> {nil, []}
    end
  end

  defp sorted_resolved_from([]), do: nil

  defp sorted_resolved_from(list),
    do: list |> Enum.uniq() |> Enum.sort_by(&{&1["part"], &1["key"], &1["file"], &1["profile"]})

  # The path variables of an endpoint in the order of the `{}` of its
  # address, typed by the `@PathVariable` parameters of its handlers
  # (`text` where they differ or none says); `nil` where the names do
  # not line up with the address.
  defp path_variables(path, address, handlers) do
    names =
      for [_, name] <- Regex.scan(~r/(?<!\$)\{([A-Za-z_][A-Za-z0-9_]*)(?::[^}]*)?\}/, path),
          do: name

    if names != [] and length(names) == length(String.split(address, "{}")) - 1,
      do: Enum.map(names, &%{"name" => &1, "type" => handlers_type(handlers, &1)})
  end

  defp handlers_type(handlers, name) do
    case handlers |> Enum.map(fn {h, _} -> variable_type(h, name) end) |> Enum.uniq() do
      [type] -> type
      _ -> "text"
    end
  end

  defp variable_type(method, name) do
    a = method.attributes
    annotations = a["parameter_annotations"] || []
    names = a["parameter_names"] || []

    (a["parameters"] || [])
    |> Enum.with_index()
    |> Enum.find_value("text", fn {type, i} ->
      with %{"values" => values} <-
             Enum.find(Enum.at(annotations, i) || [], &(&1["type"] == @path_variable)),
           ^name <- values["value"] || values["name"] || Enum.at(names, i) do
        java_type(type)
      else
        _ -> nil
      end
    end)
  end

  defp java_type(type) when type in @integers, do: "integer"
  defp java_type(type) when type in @numbers, do: "number"
  defp java_type(type) when type in ["boolean", "java.lang.Boolean"], do: "boolean"
  defp java_type("java.util.UUID"), do: "uuid"
  defp java_type(_type), do: "text"

  defp endpoint(java, ep, handlers, %{namespace: namespace} = deployment) do
    address = Contract.http_address(ep.http_method, ep.path)

    element =
      Element.new("operation", java.artifact.source, Contract.key("http", namespace, address),
        name: ep.http_method <> " " <> ep.path,
        parent: java.artifact.id,
        layers: ["spring"],
        attributes:
          compact(%{
            "contract" => Contract.attribute("call", "http", namespace, address),
            "resolved_from" => sorted_resolved_from(deployment.resolved_from),
            "shown_in" => "HTTP API",
            "http" =>
              compact(%{
                "method" => ep.http_method,
                "path" => ep.path,
                "produces" => ep.produces,
                "consumes" => ep.consumes,
                "variables" => path_variables(ep.path, address, handlers)
              })
          })
      )

    links =
      handlers
      |> Enum.uniq_by(fn {h, _} -> h.id end)
      |> Enum.map(fn {h, attrs} -> Link.new("exposes", h.id, element.id, attrs) end)

    {element, links}
  end

  ## Functional routes

  defp routes(java, archive, classes) do
    results =
      for class <- classes,
          routers = Enum.filter(Java.methods(java, class), &Routes.router?/1),
          routers != [] do
        case parse_class(archive, class) do
          {:ok, parsed} ->
            {:ok,
             for(
               m <- routers,
               p <- parsed.methods,
               "#{class.key}##{p.name}#{p.descriptor}" == m.key,
               route <- Routes.routes(java, m, p),
               do: route
             )}

          {:error, _warning} = error ->
            error
        end
      end

    {for({:ok, routes} <- results, r <- routes, do: r), for({:error, d} <- results, do: d)}
  end

  ## Messaging

  # The technology of each messaging system, and the member of its
  # attribute that names the channel.
  @channel_technologies %{
    "kafka" => {"kafka", "topic"},
    "rabbitmq" => {"amqp", "queue"},
    "jms" => {"jms", "destination"}
  }

  defp type(type, true), do: {:possible, type}
  defp type(type, false), do: type

  # Without what is only possible for a method where it is sure, too.
  defp surest(links) do
    sure = for {type, m, _, _} <- links, is_binary(type), into: MapSet.new(), do: {type, m.id}
    Enum.reject(links, &(match?({{:possible, _}, _, _, _}, &1) and possibly(&1) in sure))
  end

  defp possibly({{:possible, type}, m, _, _}), do: {type, m.id}

  # The sends whose channel the code does not say, and the others.
  defp senders(java, classes, listeners, code, templates, around) do
    default = fn class, receiver ->
      with [bean] <- MessagingSetup.templates_of(java, templates, class, receiver),
           %{topic: [_ | _] = topic} <- Enum.find(templates, &(&1.bean == bean)),
           do: Addresses.render(topic, &CodeValues.field_text(code, &1)),
           else: (_ -> nil)
    end

    failed =
      for {id, %{topics: topics}} <- around,
          topic <- topics,
          do: Messaging.failed(java.by_id[id], topic)

    (Messaging.senders(java, classes, listeners, code, default) ++ failed)
    |> Enum.split_with(&(&1.channel == :unresolved))
  end

  # What decides which records a Kafka listener gets, behind the interceptors for records and for
  # batches of its factory, and what runs when it throws.
  defp around(java, called, around) do
    opts = [mechanism: "pipeline", binding: "registration", stage: "transport"]

    for {id, %{filters: filters, runs: runs}} <- Enum.sort(around),
        requests =
          for(
            what <- filters,
            do: %{what: what, phase: "before", order: 2, possible: false, proceeds: "possible"}
          ) ++
            for(
              {what, order} <- Enum.with_index(runs),
              do: %{what: what, phase: "after_throwing", order: order, possible: true}
            ),
        {links, _missing} = AnnotationCode.links(called, java.by_id[id], requests, opts),
        link <- links,
        do: link
  end

  # Channels that methods listen on or send to: one per distinct channel
  # and namespace over the profiles. The namespace of a Kafka topic is its
  # cluster (see `kafka_cluster/2`).
  defp channels(java, listeners, classes, values, senders, publish_templates) do
    chosen = Messaging.chosen(java, classes)

    uses =
      for(
        {system, channel, m} <- listeners,
        channel != :unnamed,
        do:
          {system, channel, m, type("listens", {system, channel, m.id} in chosen), false,
           {nil, nil}}
      ) ++
        for s <- senders,
            do:
              {s.system, s.channel, s.method, type("publishes", s.possible), s.heuristic,
               place(s)}

    class_of = Map.new(classes, &{&1.key, &1})

    found =
      for {system, text, m, link, heuristic, at} <- uses,
          profile <- ConfigValues.profiles(values),
          {address, sources, problem} <- channel_addresses(values, profile, text),
          uniq: true do
        {namespace, ns_sources} = channel_namespace(values, profile, system)
        class = class_of[m.key |> String.split("#") |> hd()]

        %{
          key: {system, namespace, address},
          from:
            ConfigValues.resolved_from("address", sources) ++
              ConfigValues.resolved_from("namespace", ns_sources),
          link: {link, m, heuristic, at},
          problem: problem && {class, text, problem}
        }
      end

    groups = Enum.group_by(found, & &1.key)

    elements =
      Map.new(groups, fn {{system, namespace, address} = key, group} ->
        {technology, member} = Map.fetch!(@channel_technologies, system)

        {key,
         Element.new(
           "channel",
           java.artifact.source,
           Contract.key(technology, namespace, address),
           name: address,
           parent: java.artifact.id,
           layers: ["messaging"],
           attributes:
             compact(%{
               "contract" => Contract.attribute("message", technology, namespace, address),
               "resolved_from" => group |> Enum.flat_map(& &1.from) |> sorted_resolved_from(),
               technology => %{member => address}
             })
         )}
      end)

    links =
      for {key, group} <- groups,
          {type, m, heuristic, places} <-
            group |> Enum.map(& &1.link) |> Enum.uniq() |> merge_heuristic() |> surest(),
          name = with({:possible, name} <- type, do: name) do
        attributes =
          heuristic
          |> use_attributes(places, m)
          |> with_templates(java, name, m, places, publish_templates)

        possible = if name == type, do: %{}, else: %{"runs" => "possible"}
        Link.new(name, m.id, elements[key].id, Map.merge(attributes, possible))
      end

    problems = for %{problem: {class, _, _} = p} <- found, class != nil, uniq: true, do: p
    {elements |> Map.values() |> Enum.sort_by(& &1.key), links, problems}
  end

  ## Application events

  # A channel (technology `spring_event`) per event class that a method
  # publishes or listens to, in the namespace of each application that the
  # artifact belongs to (`SdmapSql.homes/2`), as an element of that
  # application: a module and the application that bundles it meet there.
  # A listener listens on the channel of its event class and of every
  # published event class below it (`Events.heard_by/1`: one of every event
  # also on those of payloads), and as a heuristic on the channel of
  # every class above that is published as a declared type.
  # `heard_across/1` does the same between the sources, with the last part
  # of the result.
  defp events(java, classes, archive, called, values) do
    {read, packaging} = {&class_bytes(archive, &1), archive.packaging}
    {deciding, undecided} = Events.deciding_listeners(java, classes, read)
    listeners = Events.listeners(java, classes) ++ deciding
    {publishers, unresolved} = Events.publishers(java, classes, read, java.callers)
    lifecycle = Events.lifecycle(java, classes, listeners)

    published = (publishers ++ lifecycle) |> Enum.map(& &1.event) |> Enum.uniq()

    supers =
      published
      |> Map.new(&{&1, Events.super_types(java, &1)})
      |> Events.with_libraries(java, listeners, &Libraries.above(archive, &1))

    open = for %{below: true, event: e} <- publishers, into: MapSet.new(), do: e
    events = for e <- published, into: %{}, do: {e, Events.heard(java, e, supers[e], e in open)}

    listened =
      Enum.uniq_by(
        listened(listeners, supers, events) ++ below(java, listeners, open),
        fn {event, l} -> {event, l.method.id} end
      )

    code = CodeValues.context(java, read)
    # An event that tells its type arguments leaves by its class.
    by_class = Enum.group_by(published, &elem(Java.type_arguments(&1), 0))

    {leaving, undecided_leaving} =
      Externalized.find(java, classes, Map.keys(by_class), code, values)

    listened =
      listened ++ for(l <- leaving, event <- by_class[l.event], do: {event, externalizer(l)})

    resubmitted = Externalized.resubmitted(java, classes)
    listened = listened ++ stored(listened, resubmitted)
    again = Externalized.again()
    supers = Map.put(supers, again, [])
    events = Map.put(events, again, Events.heard(java, again, [], false))
    with_listener = MapSet.new(listened, &elem(&1, 0))

    publishers =
      publishers ++ Enum.filter(lifecycle, &(&1.event in with_listener)) ++ resubmitted

    {channels, listens, publishes} = event_links(java, listened, publishers, packaging)

    warnings =
      for(m <- undecided, do: undecided_warning(java, m)) ++
        for {m, line} <- unresolved do
          at = if line, do: " (line #{line})", else: ""

          Diagnostic.warning(
            :unresolved_event_type,
            "#{m.key}: publishes an event whose class is not known#{at}",
            %{"source" => java.artifact.source, "item" => "artifact", "element" => m.id}
          )
        end

    {conditions, missing} =
      listeners
      |> Enum.filter(& &1.condition)
      |> Enum.uniq_by(& &1.method.id)
      |> Enum.map(&Events.asked(called, &1))
      |> Enum.unzip()

    used = MapSet.new(listens ++ publishes, & &1.to)
    elements = for {_key, channel} <- channels, channel.id in used, do: channel
    facts = event_facts(java, channels, publishes, listeners, {supers, events, open})
    links = listens ++ publishes ++ Enum.concat(conditions)

    warnings =
      warnings ++ Enum.concat(missing) ++ leaving_warnings(java, leaving, undecided_leaving)

    {Enum.sort_by(elements, & &1.key), links, warnings, facts, leaving}
  end

  # Each listener with its own event, whether or not something publishes it, and with
  # those of the published events that it hears.
  defp listened(listeners, supers, events) do
    heard =
      for {event, known} <- Enum.sort(events),
          by <- Events.heard_by(supers[event]) ++ Events.typed(known),
          do: {by, event}

    heard = Enum.group_by(heard, &elem(&1, 0), &elem(&1, 1))

    for l <- listeners,
        own = Events.own_event(l),
        event <- [own | Enum.flat_map(Events.asking(l), &Map.get(heard, &1, []))],
        hears = if(events[event], do: Events.hears(l[:takes], events[event]), else: :sure),
        hears != :never,
        uniq: true,
        do: {event, if(hears == :possible, do: %{l | heuristic: true}, else: l)}
  end

  # The listeners that Modulith may call again where the code asks for it: those
  # that wait for the commit, each once, now without a transaction to wait for.
  defp stored(_listened, []), do: []

  defp stored(listened, _resubmitted) do
    for {_event, %{phase: "after_commit"} = l} <- Enum.uniq_by(listened, &elem(&1, 1).method.id),
        do: {Externalized.again(), Map.merge(l, %{phase: nil, runs: "possible"})}
  end

  # Spring Modulith as the listener of an event that it sends to a broker.
  defp externalizer(leaving) do
    %{
      event: leaving.event,
      method: leaving.component,
      synchronous: false,
      phase: "after_commit",
      condition: nil,
      heuristic: false,
      runs: if(leaving.possible, do: "possible")
    }
  end

  # The message that Modulith sends for it.
  defp sent(leaving) do
    %{
      system: leaving.system,
      channel: leaving.target,
      method: leaving.component,
      heuristic: false,
      possible: false,
      at: {nil, nil},
      phase: nil,
      sent: nil
    }
  end

  defp leaving_warnings(java, leaving, undecided) do
    loc = %{"source" => java.artifact.source, "item" => "artifact"}

    for m <- undecided do
      why =
        if m.type == "function",
          do: "which events Spring Modulith sends to a broker is decided in code",
          else:
            "Spring Modulith sends this event to a broker, but the artifact bundles neither " <>
              "its library for Kafka nor that for RabbitMQ, so the channel is not known"

      Diagnostic.warning(
        :unresolved_channel,
        "#{m.key}: #{why}",
        Map.put(loc, "element", m.id)
      )
    end ++
      for %{event: event, system: system, target: target} <- leaving,
          why = lost(system, target) do
        Diagnostic.warning(
          :unresolved_channel,
          "#{event}: Spring Modulith sends this event to #{why}",
          Map.put(loc, "element", java.types[event].id)
        )
      end
  end

  defp lost("kafka", :unresolved), do: "a Kafka topic that is computed at run time"
  defp lost("kafka", _topic), do: nil

  defp lost("rabbitmq", :unresolved),
    do: "a RabbitMQ exchange that is computed at run time"

  defp lost("rabbitmq", exchange),
    do: "the RabbitMQ exchange #{exchange}; the queues bound to an exchange are not read"

  # The channels of the events by namespace and event class, and the
  # links to them. A method of another source that passes its event to a
  # publisher here (`SdmapJavaFlow`) publishes in the applications
  # that it shares with the artifact, if it shares one.
  defp event_links(java, listened, publishers, packaging) do
    homes = SdmapSql.homes(java.artifact, packaging)
    own = Enum.map(homes, &elem(&1, 1))
    artifacts = for %{type: "artifact"} = a <- packaging, into: %{}, do: {a.source, a}

    reach =
      for source <- publishers |> Enum.map(& &1.method.source) |> Enum.uniq(), into: %{} do
        theirs = SdmapSql.homes(Map.get(artifacts, source, java.artifact), packaging)
        shared = Enum.filter(own, &List.keymember?(theirs, &1, 1))
        {source, if(shared == [], do: own, else: shared)}
      end

    channels =
      for {home, namespace} <- homes,
          event <- Enum.map(publishers, & &1.event) ++ Enum.map(listened, &elem(&1, 0)),
          into: %{},
          do: {{namespace, event}, event_channel(home, namespace, event)}

    listens =
      for namespace <- own, {event, l} <- listened do
        Link.new("listens", l.method.id, channels[{namespace, event}].id, listen_attributes(l))
      end

    publishes =
      for namespace <- own,
          {event, group} <- Enum.group_by(publishers, & &1.event),
          {type, m, heuristic, places} <-
            group
            |> Enum.filter(&(namespace in reach[&1.method.source]))
            |> Enum.map(&{"publishes", &1.method, &1.heuristic, place(&1)})
            |> merge_heuristic(),
          do:
            Link.new(
              type,
              m.id,
              channels[{namespace, event}].id,
              use_attributes(heuristic, places, m)
            )

    {channels, listens, publishes}
  end

  # What the other sources need to know of the events of this one: its
  # namespaces, its listeners with the classes above their event class,
  # and the channels it publishes on, each with its event class, the
  # classes above that, whether it is a declared type and what tells who hears it. Nothing in a map
  # with one `jar` source.
  defp event_facts(%{others: []}, _channels, _publishes, _listeners, _known),
    do: nil

  defp event_facts(java, channels, publishes, listeners, {supers, events, open}) do
    reached = MapSet.new(publishes, & &1.to)

    %{
      source: java.artifact.source,
      namespaces: for({{namespace, _event}, _channel} <- channels, uniq: true, do: namespace),
      listeners:
        for l <- listeners do
          {l.method.id, Events.asking(l), listen_attributes(l), Events.super_types(java, l.event),
           l[:takes]}
        end,
      published:
        for {{namespace, event}, %{id: id}} <- Enum.sort(channels), id in reached do
          {namespace, id, event, Map.fetch!(supers, event), event in open, events[event]}
        end
    }
  end

  # The listeners of the classes below a class that is published as a
  # declared type, each with that class: they may hear such an event.
  defp below(java, listeners, open) do
    for l <- listeners,
        MapSet.size(open) > 0,
        event <- Events.super_types(java, l.event),
        event != l.event and event in open,
        do: {event, %{l | heuristic: true}}
  end

  defp undecided_warning(java, m) do
    Diagnostic.warning(
      :unresolved_event_type,
      "#{m.key}: listens to events that supportsEventType decides in code, naming no event class",
      %{"source" => java.artifact.source, "item" => "artifact", "element" => m.id}
    )
  end

  defp event_channel(home, namespace, event) do
    Element.new(
      "channel",
      home.source,
      Contract.key("spring_event", namespace, event),
      name: Descriptor.simple_name(event),
      parent: home.id,
      layers: ["messaging"],
      attributes: %{
        "contract" => Contract.attribute("message", "spring_event", namespace, event),
        "spring_event" => %{"class" => event}
      }
    )
  end

  defp listen_attributes(listener) do
    compact(%{
      "synchronous" => listener.synchronous,
      "lane" => listener[:lane],
      "errors" => if(listener[:contained], do: "contained"),
      "precedence" => listener[:precedence],
      "phase" => listener.phase,
      "condition" => listener.condition,
      "heuristic" => if(listener.heuristic, do: true),
      "beans" => listener[:beans],
      "runs" => listener[:runs]
    })
  end

  # A link found both exactly and by a heuristic is exact; it holds the
  # places of all the calls it was found at.
  defp merge_heuristic(links) do
    links
    |> Enum.group_by(fn {type, m, _, _} -> {type, m.id} end)
    |> Enum.sort()
    |> Enum.map(fn {_, [{type, m, _, _} | _] = same} ->
      {type, m, Enum.all?(same, fn {_, _, h, _} -> h end), Enum.map(same, &elem(&1, 3))}
    end)
  end

  # The attributes of a link from a method to a contract it uses: whether
  # it was found by a heuristic, the places of the calls that use it, and the phase
  # of the method after which the framework does, if none of its calls does.
  defp use_attributes(heuristic, places, method) do
    phases = for place <- places, uniq: true, do: phase(place)
    places = for place <- places, do: with({:after_method, _phase, at} <- place, do: at)
    attributes = Texts.put_places(heuristic_attribute(heuristic), places, method)

    case phases do
      [phase] when is_binary(phase) -> Map.put(attributes, "phase", phase)
      _ -> attributes
    end
  end

  defp phase({:after_method, phase, _at}), do: phase
  defp phase(_place), do: nil

  # Where a method uses a contract, or the framework after it.
  defp place(%{phase: phase} = use) when is_binary(phase),
    do: {:after_method, phase, at(use)}

  defp place(use), do: at(use)

  defp at(%{at: at}), do: at
  defp at(%{line: line, node: node, possible: true}), do: {line, node, :unsure}
  defp at(%{line: line, node: node}), do: {line, node}
  defp at(_use), do: {nil, nil}

  defp heuristic_attribute(true), do: %{"heuristic" => true}
  defp heuristic_attribute(_exact), do: %{}

  defp channel_addresses(values, profile, {:pattern, regex}) do
    case channel_address(values, profile, regex) do
      {regex, sources, nil} -> for t <- Messaging.topics(regex), do: {t, sources, nil}
      _ -> []
    end
  end

  defp channel_addresses(values, profile, text), do: [channel_address(values, profile, text)]

  defp channel_address(values, profile, text) do
    case ConfigValues.resolve_profile(values, profile, text) do
      {:ok, value, sources} -> {String.trim(value), sources, nil}
      {:error, reason} -> {text, [], reason}
    end
  end

  defp channel_namespace(values, profile, "kafka"), do: Kafka.cluster(values, profile)
  defp channel_namespace(_values, _profile, _system), do: {nil, []}

  ## gRPC

  # The gRPC operations that Spring gRPC services expose and its clients
  # request (see `SdmapSpring.Grpc`): one per distinct namespace and gRPC
  # method over the profiles. An operation that an earlier analyzer
  # already created is linked, not created again.
  defp grpc(java, classes, values, archive, beans, bean_links) do
    read = &class_bytes(archive, &1)

    code = CodeValues.context(java, read)
    {channel_beans, bean_uses} = GrpcBeans.beans(java, classes, code)

    uses = Grpc.uses(java, classes, read, archive.links, grpc_bean_uses(java, bean_uses))
    servers = if uses == [], do: [], else: grpc_servers(values)

    found =
      for use <- uses,
          {namespace, from} <- grpc_namespaces(use, values, servers),
          uniq: true,
          do: %{key: {namespace, use.rpc["address"]}, use: use, from: from}

    groups = found |> Enum.group_by(& &1.key) |> Enum.sort()

    elements =
      for {{namespace, address}, [first | _] = group} <- groups,
          into: %{},
          do:
            {{namespace, address},
             SdmapSdk.Grpc.operation(
               java.artifact,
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
              elements[key].id,
              same
              |> Enum.flat_map(&Map.get(&1.use, :clients, []))
              |> clients_attribute(
                same
                |> Enum.all?(& &1.use.heuristic)
                |> heuristic_attribute()
                |> Link.join_places(Enum.map(same, &Map.get(&1.use, :found, %{})))
              )
            )

    new =
      for {_, e} <- Enum.sort_by(elements, &elem(&1, 0)),
          not Map.has_key?(archive.by_id, e.id),
          do: e

    by_id = archive.by_id |> Map.merge(beans) |> Map.merge(Map.new(new, &{&1.id, &1}))

    carries =
      SdmapSdk.Grpc.carries_of_new(
        for({key, [first | _]} <- groups, do: {elements[key], first.use.rpc}),
        new,
        by_id
      )

    {services, represents} =
      SdmapSdk.Grpc.services(java.artifact, links, by_id, archive.links ++ bean_links)

    interceptors = Grpc.interceptors(java, classes, uses)

    represented =
      SdmapSdk.Grpc.representatives(by_id, archive.links ++ bean_links ++ represents)

    {setup, builds} =
      SdmapSdk.Grpc.setup(
        java.artifact,
        grpc_setup(java, classes, uses, values) ++
          grpc_bean_channels(channel_beans, values) ++
          for(i <- interceptors, do: interceptor_thing(i, represented)),
        Map.merge(by_id, Map.new(services, &{&1.id, &1})),
        archive.links ++ represents
      )

    intercepts = grpc_intercepts(java.artifact, interceptors, uses, values, by_id)
    {new ++ services ++ setup, links ++ carries ++ represents ++ builds ++ intercepts}
  end

  # Calls through channel beans, as uses of gRPC methods, in the
  # namespace of the bean's target, through the bean's channel.
  defp grpc_bean_uses(java, bean_uses) do
    for u <- bean_uses,
        u.channel.target != nil,
        do: %{
          method: u.method,
          link: "requests",
          rpc: u.rpc,
          channel: nil,
          heuristic: false,
          found: u.found,
          target: u.channel.target,
          clients: [
            SdmapSpec.Id.element_id(
              "component",
              java.artifact.source,
              SdmapSdk.Grpc.channel_key("spring", u.channel.bean)
            )
          ]
        }
  end

  # The channel beans, with their targets in the configuration without a
  # profile, each representing its @Bean method.
  defp grpc_bean_channels(channel_beans, values) do
    for c <- channel_beans do
      {target, from} =
        if c.target, do: configured(values, c.target, "target"), else: {nil, []}

      SdmapSdk.Grpc.channel("spring", c.bean, target, from, [c.method])
    end
  end

  defp clients_attribute([], attributes), do: attributes

  defp clients_attribute(ids, attributes),
    do: Map.put(attributes, "clients", ids |> Enum.uniq() |> Enum.sort())

  # An interceptor stands for its bean (or class), or the @Bean method
  # that builds it.
  defp interceptor_thing(i, represented) do
    stands_for =
      if i.element.type == "unit",
        do: SdmapSdk.Grpc.representative(i.element, represented),
        else: i.element

    SdmapSdk.Grpc.interceptor("spring", i.id, i.name, i.side, [stands_for])
  end

  # Global server interceptors apply to every Spring gRPC service, global
  # client interceptors to every channel of Spring gRPC, the others to the
  # services that name them.
  defp grpc_intercepts(artifact, interceptors, uses, values, by_id) do
    services =
      for u <- uses, u.link == "exposes", uniq: true, do: class_key(u.method)

    channels =
      for name <- Grpc.channel_names(values, uses), do: SdmapSdk.Grpc.channel_key("spring", name)

    for i <- interceptors,
        {to_key, global} <- intercepted(i, services, channels),
        uniq: true,
        do:
          SdmapSdk.Grpc.intercepts(artifact, "spring", i.id, to_key,
            from: SdmapSdk.Grpc.intercept_call(i.element, i.id, by_id),
            global: global,
            order: i.order
          )
  end

  defp intercepted(%{applies: :all, side: "server"}, services, _channels),
    do: for(c <- Enum.sort(services), do: {SdmapSdk.Grpc.service_key(c), true})

  defp intercepted(%{applies: :all, side: "client"}, _services, channels),
    do: for(c <- channels, do: {c, true})

  defp intercepted(%{applies: classes}, services, _channels),
    do: for(c <- classes, c in services, do: {SdmapSdk.Grpc.service_key(c), false})

  defp class_key(method), do: method.key |> String.split("#", parts: 2) |> hd()

  # What Spring gRPC builds: the server, if it registers services, and a
  # channel for each channel name that the code uses or the configuration
  # names, with the values of the configuration without a profile.
  defp grpc_setup(java, classes, uses, values) do
    if Grpc.spring_grpc?(java, classes) do
      server =
        if Enum.any?(uses, &(&1.link == "exposes")) do
          {port, from} = configured(values, "${spring.grpc.server.port:9090}", "port")
          [SdmapSdk.Grpc.server("spring", port, from)]
        else
          []
        end

      channels =
        for name <- Grpc.channel_names(values, uses) do
          {target, from} = Grpc.channel_target(values, "default", name)

          SdmapSdk.Grpc.channel(
            "spring",
            name,
            target,
            ConfigValues.resolved_from("target", from)
          )
        end

      server ++ channels
    else
      []
    end
  end

  defp configured(values, text, part) do
    case ConfigValues.resolve_profile(values, "default", text) do
      {:ok, value, sources} -> {value, ConfigValues.resolved_from(part, sources)}
      {:error, _} -> {nil, []}
    end
  end

  # The namespaces of the application's own services, one per distinct
  # namespace over the profiles, with where they came from.
  defp grpc_servers(values) do
    values
    |> deployments()
    |> Enum.group_by(& &1.namespace, & &1.resolved_from)
    |> Enum.map(fn {namespace, froms} ->
      {namespace, froms |> List.flatten() |> Enum.filter(&(&1["part"] == "namespace"))}
    end)
    |> Enum.sort_by(&(elem(&1, 0) || ""))
  end

  defp grpc_namespaces(%{target: target}, values, _servers) do
    for profile <- ConfigValues.profiles(values),
        {:ok, value, sources} <- [ConfigValues.resolve_profile(values, profile, target)],
        uniq: true,
        do: {Contract.grpc_namespace(value), ConfigValues.resolved_from("namespace", sources)}
  end

  defp grpc_namespaces(%{channel: nil}, _values, servers), do: servers

  defp grpc_namespaces(%{channel: channel}, values, _servers) do
    for profile <- ConfigValues.profiles(values), uniq: true do
      {namespace, sources} = Grpc.channel_namespace(values, profile, channel)
      {namespace, ConfigValues.resolved_from("namespace", sources)}
    end
  end

  ## Remote endpoints

  # The operations that Feign clients and Spring's HTTP clients request.
  defp remotes(java, classes, clients, feign_clients) do
    feign =
      for r <- Clients.remote_endpoints(java, classes),
          m <- r.methods,
          do: %{
            namespace: service_namespace(r.service),
            http_method: r.http_method,
            path: r.path,
            service: r.service,
            method: m,
            heuristic: false,
            resolved_from: [],
            clients: feign_clients_of(java, classes, feign_clients, m)
          }

    found =
      (feign ++ clients)
      |> Enum.group_by(&{&1.namespace, Contract.http_address(&1.http_method, &1.path)})
      |> Enum.sort()
      |> Enum.map(fn {{namespace, address}, [first | _] = group} ->
        service = Map.get(first, :service)

        element =
          Element.new("operation", java.artifact.source, Contract.key("http", namespace, address),
            name: [first.http_method, first.path] |> Enum.reject(&is_nil/1) |> Enum.join(" "),
            parent: java.artifact.id,
            layers: ["clients"],
            attributes:
              compact(%{
                "contract" => Contract.attribute("call", "http", namespace, address),
                "resolved_from" =>
                  group |> Enum.flat_map(& &1.resolved_from) |> sorted_resolved_from(),
                "http" =>
                  compact(%{
                    "method" => first.http_method,
                    "path" => first.path,
                    "service" => service
                  })
              })
          )

        {element, request_links(group, element)}
      end)

    {Enum.map(found, &elem(&1, 0)), Enum.flat_map(found, &elem(&1, 1))}
  end

  # What a handler forwards to (`return "forward:/orders"`), as a request that the
  # application makes to itself with the method that it got, where one of its
  # endpoints serves it. Others are files or servlets.
  defp forwards(java, served, facts) do
    for {namespace, served} <- Enum.group_by(served, &namespace(elem(&1, 2))),
        found = Enum.flat_map(served, fn {_, _, info} -> forwarded(info, facts) end),
        found != [],
        addresses = for({element, _, _} <- served, do: element.attributes["contract"]["address"]),
        known = PatternPairs.between("http", Enum.map(found, &elem(&1, 0)), addresses),
        known = MapSet.new(known, &elem(&1, 0)),
        {address, forwards} <- Enum.group_by(Enum.uniq(found), &elem(&1, 0), &elem(&1, 1)),
        address in known do
      http = hd(forwards).http

      element =
        Element.new("operation", java.artifact.source, Contract.key("http", namespace, address),
          name: http["method"] <> " " <> http["path"],
          parent: java.artifact.id,
          layers: ["spring"],
          attributes: %{
            "contract" => Contract.attribute("call", "http", namespace, address),
            "http" => http
          }
        )

      {element, request_links(forwards, element)}
    end
    |> Enum.unzip()
    |> then(fn {elements, links} -> {elements, Enum.concat(links)} end)
  end

  defp namespace(info), do: info.operation.attributes["contract"]["namespace"]

  defp forwarded(%{operation: %{attributes: %{"http" => %{"method" => http}}}} = info, facts) do
    for method <- info.handlers,
        views = facts[method.id]["views"] || [],
        %{"kind" => "forward", "target" => "/" <> _ = target} = view <- views do
      path = Http.join(info.context_path, target)
      line = view["line"]
      one? = Enum.count(views, &(&1["line"] == line)) == 1

      {Contract.http_address(http, path),
       %{
         http: %{"method" => http, "path" => path},
         method: method,
         heuristic: false,
         at: if(one?, do: {line, nil}, else: {line, nil, :unsure}),
         phase: "after_returning"
       }}
    end
  end

  # One link per requesting method, heuristic only if every way it was
  # found is, with the clients it goes through, if any.
  defp request_links(group, element) do
    for {_, [r | _] = rs} <- group |> Enum.group_by(& &1.method.id) |> Enum.sort() do
      heuristic = Enum.all?(rs, & &1.heuristic)
      clients = for r <- rs, bean <- Map.get(r, :clients, []), do: client_id(element, bean)
      places = Enum.map(rs, &place/1)
      attributes = use_attributes(heuristic, places, r.method)

      attributes =
        if clients == [],
          do: attributes,
          else: Map.put(attributes, "clients", clients |> Enum.uniq() |> Enum.sort())

      Link.new("requests", r.method.id, element.id, attributes)
    end
  end

  # Spring Data JPA's named queries beside the classes.
  defp named_queries_file(archive) do
    found =
      for %{prefix: prefix} = part <- archive.parts,
          prefix != nil,
          {:ok, content} <- [read_entry(part, prefix <> "META-INF/jpa-named-queries.properties")],
          do: content

    if found != [], do: found |> Enum.reverse() |> Enum.join("\n")
  end

  # An EAR holds its classes in its modules.
  # What the other artifacts of the application have for the endpoints, if any.
  defp web_parts(_java, _archive, []), do: {[], MapSet.new()}

  defp web_parts(java, archive, _served) do
    applications = for {application, _files} <- archive.applications, do: application
    WebParts.of_others(archive.web_parts, java.artifact.source, applications)
  end

  defp class_bytes(archive, class) do
    case part(archive, class.source) do
      nil -> archive.others.(class)
      %{prefix: nil} -> {:error, :no_classes}
      part -> read_entry(part, class_entry(part, class))
    end
  end

  defp part(archive, source), do: archive.by_source[source]

  defp class_entry(part, class),
    do: part.prefix <> String.replace(class.key, ".", "/") <> ".class"

  defp read_entry(part, entry) do
    case part.classes do
      %{^entry => read} ->
        read

      _ ->
        with %{} = e <- Map.get(part.by_name, entry, {:error, :missing}),
             do: Zip.read(part.bytes, e)
    end
  end

  # The class files below the classpath root, each read once, since most
  # steps read them all; by entry name, the first entry of a name.
  defp class_entries(_bytes, _entries, nil), do: %{}

  defp class_entries(bytes, entries, prefix) do
    for e <- Enum.reverse(entries),
        String.starts_with?(e.name, prefix) and String.ends_with?(e.name, ".class"),
        into: %{},
        do: {e.name, Zip.read(bytes, e)}
  end

  defp placeholder_warnings(java, problems) do
    for {class, text, reason} <-
          problems |> Enum.uniq() |> Enum.sort_by(&{elem(&1, 0).key, elem(&1, 1)}) do
      Diagnostic.warning(
        :unresolved_placeholder,
        "#{class.key}: the address #{inspect(text)} stays as written: #{placeholder_reason(reason)}",
        %{"source" => java.artifact.source, "item" => "artifact", "element" => class.id}
      )
    end
  end

  ## HTTP clients

  # The ids of the setup components of the clients a request is made on.
  defp with_clients(request, java, http_clients) do
    class = request[:class] || java.by_id[request.method.parent]

    case HttpClientSetup.clients_of(java, http_clients, class, Map.get(request, :receiver)) do
      [] -> request
      beans -> Map.put(request, :clients, beans)
    end
  end

  # The Feign clients whose interface declares or inherits a method.
  defp feign_clients_of(java, classes, feign_clients, method) do
    for c <- feign_clients,
        class = Enum.find(classes, &(&1.key == c.bean)),
        class != nil,
        Enum.any?(Java.hierarchy(java, class), &(&1.id == method.parent)),
        do: c.bean
  end

  defp client_id(%Element{source: source}, bean),
    do: SdmapSpec.Id.element_id("component", source, HttpClientSetup.client_key(bean))

  # The setup of HTTP (`setup http`): a component for each client, which
  # represents its @Bean method, if any, and for each
  # interceptor, which represents its class or the @Bean method of its
  # lambda, linked to the clients with `intercepts` in the order they run.
  defp http_setup(_java, [], _beans, _existing), do: {[], []}

  defp http_setup(java, clients, beans, existing) do
    artifact = java.artifact
    by_id = Map.merge(java.by_id, beans)

    components = SdmapSdk.Grpc.representatives(by_id, existing)
    client_things = Enum.map(clients, &client_thing/1)

    interceptor_things =
      for i <-
            clients
            |> Enum.flat_map(& &1.interceptors)
            |> Enum.uniq_by(& &1.id)
            |> Enum.sort_by(& &1.id) do
        %{
          framework: "spring",
          key: HttpClientSetup.interceptor_key(i.id),
          name: i.name,
          kind: "interceptor",
          members: %{"side" => "client"},
          resolved_from: [],
          methods: represented_by(java, i, components)
        }
      end

    {elements, links} =
      SdmapSdk.Setup.things(
        artifact,
        {"http", "HTTP"},
        client_things ++ interceptor_things,
        by_id,
        existing
      )

    intercepts =
      for c <- clients,
          {i, order} <- Enum.with_index(c.interceptors),
          uniq: true,
          do:
            SdmapSdk.Aspect.intercepts(
              interceptor_code(java, i),
              SdmapSpec.Id.element_id(
                "component",
                artifact.source,
                HttpClientSetup.client_key(c.bean)
              ),
              phase: i.phase,
              mechanism: "pipeline",
              binding: if(i.global, do: "global", else: "registration"),
              stage: "transport",
              order: order
            )

    {elements, links ++ intercepts}
  end

  # A client bean stands for its @Bean method. A Feign client stands for
  # nothing: its interface's methods are the requests, which its
  # interceptors frame, not every call of them.
  defp client_thing(c) do
    %{
      framework: "spring",
      key: HttpClientSetup.client_key(c.bean),
      name: c.name,
      kind: "client",
      members: %{"name" => c.name, "class" => c.type},
      resolved_from: [],
      methods: List.wrap(c.method)
    }
  end

  # A class, or else a method, by its key.
  defp represented(_java, nil), do: nil

  defp represented(java, key),
    do: java.types[key] || own_function(java, key)

  defp own_function(java, key) do
    with %{} = class <- java.classes[key |> String.split("#", parts: 2) |> hd()],
         do: java.by_id[SdmapSpec.Id.element_id("function", class.source, key)]
  end

  # The method whose code runs: a lambda's body, else the method `runs`
  # of the interceptor's class, if the map holds it; else the
  # interceptor's component.
  defp interceptor_code(java, interceptor),
    do: interceptor_code(java, interceptor, &HttpClientSetup.interceptor_key/1)

  defp interceptor_code(java, %{id: id, code: code, runs: runs}, key) do
    method =
      case code do
        nil ->
          with %Element{} = element <- java.types[id] do
            Enum.find(
              Java.methods(java, element),
              &(Java.method_name(&1) == runs and
                  "bridge" not in (&1.attributes["access"] || []) and
                  "synthetic" not in (&1.attributes["access"] || []))
            )
          end

        key ->
          own_function(java, key)
      end

    case method do
      %Element{id: method_id} ->
        method_id

      _ ->
        SdmapSpec.Id.element_id("component", java.artifact.source, key.(id))
    end
  end

  ## Messaging setup

  # The setup keys of the templates that each send is made on, by the
  # method that decides its channel and the place there.
  defp publish_templates(java, by_system, receivers, senders) do
    found =
      for %{sent: {method_id, _} = sent} = send <- senders,
          {:ok, receiver} <- [Map.fetch(receivers, sent)],
          class = java.by_id[java.by_id[method_id].parent],
          {system, templates} <- by_system,
          bean <- MessagingSetup.templates_of(java, templates, class, receiver),
          uniq: true,
          do: {{send.method.id, send.at}, MessagingSetup.template_key(system, bean)}

    Enum.group_by(found, &elem(&1, 0), &elem(&1, 1))
  end

  # A `publishes` link names the templates its sends are made on.
  defp with_templates(attributes, java, "publishes", method, places, publish_templates) do
    ids =
      for place <- places,
          key <- Map.get(publish_templates, {method.id, place}, []),
          uniq: true,
          do: setup_id(java, key)

    if ids == [], do: attributes, else: Map.put(attributes, "clients", Enum.sort(ids))
  end

  defp with_templates(attributes, _java, _type, _method, _places, _publish_templates),
    do: attributes

  defp setup_id(java, key), do: SdmapSpec.Id.element_id("component", java.artifact.source, key)

  # The setup of Kafka or AMQP (RabbitMQ): a component for each template
  # and listener container factory, which represents its @Bean method, if
  # any, and for each interceptor. A template's interceptors intercept it;
  # a factory's intercept each listener method that it runs.
  defp messaging_setup(_java, _classes, _system, {[], [], []}, _beans, _existing), do: {[], []}

  defp messaging_setup(
         java,
         classes,
         {system, tech},
         {templates, factories, leaving},
         beans,
         existing
       ) do
    by_id = Map.merge(java.by_id, beans)
    components = SdmapSdk.Grpc.representatives(by_id, existing)
    key = &MessagingSetup.interceptor_key(system, &1)
    producing = templates |> Enum.flat_map(& &1.interceptors) |> MapSet.new(& &1.id)

    interceptor_things =
      for i <-
            (templates ++ factories)
            |> Enum.flat_map(& &1.interceptors)
            |> Enum.uniq_by(& &1.id)
            |> Enum.sort_by(& &1.id) do
        %{
          framework: "spring",
          key: key.(i.id),
          name: i.name,
          kind: "interceptor",
          members: %{
            "side" => if(MapSet.member?(producing, i.id), do: "producer", else: "consumer")
          },
          resolved_from: [],
          methods: represented_by(java, i, components)
        }
      end

    {elements, links} =
      SdmapSdk.Setup.things(
        java.artifact,
        tech,
        Enum.map(
          templates,
          &bean_thing(MessagingSetup.template_key(system, &1.bean), &1, "template")
        ) ++
          Enum.map(
            factories,
            &bean_thing(MessagingSetup.factory_key(system, &1.bean), &1, "listener_factory")
          ) ++
          interceptor_things ++ Enum.map(leaving, &externalizer_thing/1),
        by_id,
        existing
      )

    producer =
      for t <- templates,
          {i, order} <- Enum.with_index(t.interceptors),
          uniq: true,
          do:
            messaging_intercepts(
              java,
              {key, i},
              setup_id(java, MessagingSetup.template_key(system, t.bean)),
              order
            )

    by_factory = Map.new(factories, &{&1.bean, &1})

    consumer =
      for {^system, _channel, m} <- Messaging.listeners(java, classes),
          f = by_factory[MessagingSetup.factory_of(java, system, m)],
          f != nil,
          {i, order} <- Enum.with_index(f.interceptors),
          uniq: true,
          do: java |> messaging_intercepts({key, i}, m.id, order) |> dropping(by_id)

    {elements, links ++ producer ++ consumer}
  end

  defp externalizer_thing(%{component: component, event: event}) do
    %{
      framework: "spring",
      key: component.key,
      name: component.name,
      kind: "event_externalizer",
      members: %{"class" => event},
      resolved_from: [],
      methods: []
    }
  end

  defp bean_thing(key, bean, kind) do
    %{
      framework: "spring",
      key: key,
      name: bean.bean,
      kind: kind,
      members: %{"name" => bean.bean, "class" => bean.type},
      resolved_from: [],
      methods: List.wrap(bean.method)
    }
  end

  defp represented_by(java, interceptor, components) do
    case represented(java, interceptor.represents) do
      nil -> []
      element -> [SdmapSdk.Grpc.representative(element, components)]
    end
  end

  defp messaging_intercepts(java, {key, interceptor}, to, order) do
    SdmapSdk.Aspect.intercepts(
      interceptor_code(java, interceptor, key),
      to,
      phase: interceptor.phase,
      mechanism: "pipeline",
      binding: if(interceptor.global, do: "global", else: "registration"),
      stage: "transport",
      order: order
    )
  end

  # A listener does not get a record or message for which its interceptor returns null.
  defp dropping(link, by_id) do
    flow = by_id[link.from] && by_id[link.from].attributes["control_flow"]

    null? =
      for %{"kind" => "return", "value" => value} <- SdmapSdk.ControlFlow.nodes(flow),
          one <- value["one_of"] || [value],
          do: one == %{"constant" => "null"}

    if Enum.any?(null?),
      do: %{link | attributes: Map.put(link.attributes, "proceeds", "possible")},
      else: link
  end

  defp interceptor_warnings(java, unresolved) do
    for u <- unresolved do
      at = if u.line, do: " (line #{u.line})", else: ""

      Diagnostic.warning(
        :interceptor_not_resolved,
        "#{u.method.key}#{at}: an HTTP client registers an interceptor whose class the code does not show, such as a lambda",
        %{"source" => java.artifact.source, "item" => "artifact", "element" => u.method.id}
      )
    end
  end

  defp url_warnings(java, unresolved) do
    for u <- Enum.sort_by(unresolved, &{&1.method.key, &1.line}) do
      at = if u.line, do: " (line #{u.line})", else: ""

      Diagnostic.warning(
        :unresolved_url,
        "#{u.method.key}#{at}: the URL of an HTTP request has no constant part, so its operation is not known",
        %{"source" => java.artifact.source, "item" => "artifact", "element" => u.method.id}
      )
    end
  end

  defp channel_warnings(java, unresolved) do
    for s <- unresolved |> Enum.uniq_by(&{&1.method.key, elem(&1.at, 0)}) do
      line = elem(s.at, 0)
      at = if line, do: " (line #{line})", else: ""

      Diagnostic.warning(
        :unresolved_channel,
        "#{s.method.key}#{at}: the topic or queue of a message has no constant part, so its channel is not known",
        %{"source" => java.artifact.source, "item" => "artifact", "element" => s.method.id}
      )
    end
  end

  defp listener_warnings(java, listeners, values) do
    for {_system, channel, m} <- listeners, what = unknown_channel(channel, values) do
      Diagnostic.warning(
        :unresolved_channel,
        "#{m.key}: listens to #{what}, so its channel is not known",
        %{"source" => java.artifact.source, "item" => "artifact", "element" => m.id}
      )
    end
  end

  defp unknown_channel(:unnamed, _values), do: "a queue that the broker names"

  defp unknown_channel({:pattern, _} = pattern, values) do
    if Enum.any?(ConfigValues.profiles(values), &(channel_addresses(values, &1, pattern) == [])),
      do: "topics by a regular expression that is not read"
  end

  defp unknown_channel(_name, _values), do: nil

  defp placeholder_reason({:unresolved, key}), do: "no value or default for #{key}"
  defp placeholder_reason({:cycle, key}), do: "the value of #{key} leads back to it"
  defp placeholder_reason(:too_deep), do: "placeholders nested too deep"

  # A Feign client's service is a namespace if it is a plain name, not a
  # `${…}` placeholder or a URL.
  defp service_namespace(service) do
    if String.contains?(service, ["${", "/", ":"]), do: nil, else: Contract.namespace(service)
  end

  # Operations of the same address and namespace are one element, such as
  # an endpoint that two mappings spell differently, or an endpoint that the
  # artifact both serves and requests. The first by key and name gives the
  # name; layers and technology attributes are joined.
  defp merge_contracts(elements) do
    elements
    |> Enum.sort_by(&{&1.key, &1.name})
    |> Enum.chunk_by(& &1.id)
    |> Enum.map(fn [first | rest] ->
      Enum.reduce(rest, first, fn e, acc ->
        %{
          acc
          | layers: Enum.sort(Enum.uniq(acc.layers ++ e.layers)),
            attributes:
              Map.merge(acc.attributes, e.attributes, fn
                "contract", c, _ -> c
                _technology, a, b when is_map(a) and is_map(b) -> Map.merge(b, a)
                _key, a, _ -> a
              end)
        }
      end)
    end)
  end

  ## Jobs

  defp jobs(java, classes) do
    found =
      for class <- classes,
          method <- Java.methods(java, class),
          attrs <- Beans.schedules(java, method),
          do: {schedule_address(attrs), attrs, class, method}

    # One trigger per schedule, named after the methods it starts (such as
    # `CleanupJob.run`); its address is the schedule.
    by_address =
      found
      |> Enum.group_by(&elem(&1, 0))
      |> Map.new(fn {address, [{_, attrs, _, _} | _] = runs} ->
        name =
          runs
          |> Enum.map(fn {_, _, class, method} ->
            (class.key |> String.split(".") |> List.last()) <> "." <> Java.method_name(method)
          end)
          |> Enum.uniq()
          |> Enum.sort()
          |> Enum.join(", ")

        {address,
         Element.new("trigger", java.artifact.source, Contract.key("schedule", nil, address),
           name: name,
           parent: java.artifact.id,
           layers: ["jobs", "spring"],
           attributes: %{
             "contract" => Contract.attribute("trigger", "schedule", nil, address),
             "schedule" => attrs
           }
         )}
      end)

    links =
      for {address, _attrs, _class, method} <- found,
          do: Link.new("handles", method.id, by_address[address].id)

    {by_address |> Map.values() |> Enum.sort_by(& &1.key), Enum.uniq_by(links, &Link.sort_key/1)}
  end

  @schedule_parts ~w(cron zone fixed_rate fixed_delay initial_delay time_unit)

  # The canonical address of a schedule (see the technology `schedule`).
  defp schedule_address(attrs) do
    case for(k <- @schedule_parts, v = attrs[k], v != nil, do: "#{k} #{v}") do
      [] -> "unspecified"
      parts -> Enum.join(parts, ", ")
    end
  end

  ## Configuration

  defp config(java, classes, files, environment) do
    defined =
      for f <- files,
          {:ok, profile} <- [Config.config_file(f.path)],
          key <- elem(file_keys(f), 0),
          do: {key, f.entry, profile, f.source}

    file_keys = defined |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    reads =
      Enum.uniq(
        for(class <- classes, read <- class_reads(java, class, file_keys), do: read) ++
          environment.reads
      )

    keys =
      Enum.uniq(
        file_keys ++
          Enum.map(reads, &elem(&1, 1)) ++
          Map.keys(environment.required) ++ MapSet.to_list(environment.secret)
      )

    by_key = Enum.group_by(defined, &elem(&1, 0))

    properties =
      Map.new(keys, fn key ->
        defs = Map.get(by_key, key, [])

        artifact = if defs == [], do: java.artifact, else: java.artifacts[elem(hd(defs), 3)]

        {key,
         Element.new("config_property", artifact.source, key,
           parent: artifact.id,
           layers: ["config"],
           attributes:
             compact(%{
               "defined_in" => defs |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort(),
               "profiles" => defs |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Enum.sort(),
               "required" => environment.required[key],
               "secret" => MapSet.member?(environment.secret, key) || nil
             })
         )}
      end)

    links = for {from, key} <- reads, do: Link.new("reads_config", from.id, properties[key].id)
    {properties |> Map.values() |> Enum.sort_by(& &1.key), links}
  end

  # The keys a configuration file defines, and the lines of a YAML file
  # that were skipped.
  defp file_keys(f) do
    if Path.extname(f.path) in [".yml", ".yaml"],
      do: Yaml.keys(f.content),
      else: {Properties.keys(f.content), []}
  end

  defp config_warnings(files) do
    for f <- files,
        {:ok, _profile} <- [Config.config_file(f.path)],
        {line, reason} <- elem(file_keys(f), 1) do
      Diagnostic.warning(
        :skipped_yaml_line,
        "skipped line #{line} of a YAML configuration file: #{yaml_reason(reason)}",
        %{"source" => f.source, "item" => "artifact", "entry" => f.entry}
      )
    end
  end

  defp yaml_reason(:merge_key), do: "merge keys (<<) are not followed"
  defp yaml_reason(:complex_key), do: "complex keys (?) are not supported"
  defp yaml_reason(:tab_indent), do: "tabs are not allowed for indentation"
  defp yaml_reason(:too_deep), do: "nested too deep"
  defp yaml_reason(:unknown), do: "not a key"

  # {element, key} pairs: what the class and its methods read.
  defp class_reads(java, class, file_keys) do
    # A @ConfigurationProperties class binds the keys of its fields.
    bound =
      case Beans.properties_prefix(java, class) do
        nil -> []
        prefix -> Beans.bound_keys(class, prefix)
      end

    xml = for bean <- Map.get(java.xml_beans, class.key, []), key <- bean.keys, do: key
    own = Enum.uniq(Beans.value_keys(java, class) ++ bound ++ xml)

    methods =
      for m <- Java.methods(java, class),
          key <- Beans.value_keys(java, m) ++ bound_by_prefix(java, m, file_keys),
          do: {m, key}

    for(key <- own, do: {class, key}) ++ methods
  end

  # A @ConfigurationProperties @Bean method binds the keys under its prefix.
  defp bound_by_prefix(java, method, file_keys) do
    case Beans.properties_prefix(java, method) do
      nil -> []
      prefix -> prefixed(file_keys, prefix)
    end
  end

  defp prefixed(keys, prefix), do: Enum.filter(keys, &String.starts_with?(&1, prefix <> "."))

  ## Templates rendered by controllers

  defp renders(_java, _archive, _classes, [], _facts), do: {[], []}

  defp renders(java, archive, classes, templates, facts) do
    by_view =
      for t <- Enum.sort_by(templates, & &1.key),
          view = t.attributes["view_name"],
          view != nil,
          reduce: %{} do
        acc -> Map.put_new(acc, view, t)
      end

    results =
      for class <- classes, renders_views?(java, class) do
        case parse_class(archive, class) do
          {:ok, parsed} ->
            {:ok, class_renders(java, class, parsed, by_view, facts)}

          {:error, _warning} = error ->
            error
        end
      end

    {for({:ok, links} <- results, link <- links, do: link), for({:error, d} <- results, do: d)}
  end

  # Annotated controllers without response bodies, and beans declared in
  # Spring XML as URL handlers.
  defp renders_views?(java, class) do
    Web.view_controller?(java, class) or
      (Map.has_key?(java.xml_beans, class.key) and
         "controller" in Beans.stereotypes(java, class))
  end

  defp parse_class(archive, class) do
    with {:ok, bytes} <- class_bytes(archive, class), {:ok, parsed} <- ClassFile.parse(bytes) do
      {:ok, parsed}
    else
      {:error, reason} ->
        part = part(archive, class.source)
        message = "skipped a class file: #{reason}"
        {:error, warning(:invalid_class_file, message, part, class_entry(part, class))}
    end
  end

  # Sure for a view that the handler returns, a guess for any other text that names one.
  defp class_renders(java, class, parsed, by_view, facts) do
    methods = Map.new(Java.methods(java, class), &{&1.key, &1})

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        not Web.response_body?(java, element),
        view <- Enum.uniq(m.strings),
        template = by_view[view],
        template != nil do
      views = facts[element.id]["views"] || []
      sure? = Enum.any?(views, &match?(%{"kind" => "view", "target" => ^view}, &1))
      Link.new("renders", element.id, template.id, heuristic_attribute(not sure?))
    end
  end

  ## Components

  # A bean for each class with a stereotype, which represents the class.
  # An annotation type with a stereotype is a custom stereotype, not a bean.
  defp components(java, classes) do
    classes
    |> Enum.reject(&(&1.attributes["kind"] == "annotation"))
    |> Enum.flat_map(fn class ->
      case Beans.stereotypes(java, class) do
        [] ->
          []

        stereotypes ->
          component =
            Element.new("component", class.source, class.key,
              name: class.name,
              parent: java.artifacts[class.source].id,
              layers: ["spring"],
              attributes: %{"framework" => "spring", "stereotypes" => stereotypes}
            )

          [{component, Link.new("represents", component.id, class.id)}]
      end
    end)
    |> Enum.unzip()
  end

  # Entry links with the beans that each method runs on, where they are not
  # just of its own class.
  defp with_beans(links, java) do
    below = Beans.below(java)

    for %{attributes: a} = l <- links do
      if l.type in ["listens", "handles"] and not is_map_key(a, "beans"),
        do: %{
          l
          | attributes: Map.merge(a, on_beans(Beans.running(java, below, java.by_id[l.from])))
        },
        else: l
    end
  end

  defp on_beans(nil), do: %{}
  defp on_beans(keys), do: %{"beans" => keys}

  ## Enrichments

  defp enrichments(java, classes, handler_ids, views, requests, channel_links) do
    listener_ids = for l <- channel_links, l.type == "listens", into: MapSet.new(), do: l.from

    client_ids = MapSet.new(requests, & &1.from)

    ids = %{handler: handler_ids, listener: listener_ids, client: client_ids}

    Enum.flat_map(classes, fn class ->
      stereotypes = Beans.stereotypes(java, class)

      class_enrichment =
        if stereotypes == [],
          do: [],
          else: [
            Enrichment.new(class.id,
              layers: ["spring"],
              attributes: %{"spring" => %{"stereotypes" => stereotypes}}
            )
          ]

      method_enrichments =
        for m <- Java.methods(java, class),
            roles = method_roles(java, m, ids),
            roles != [],
            do:
              Enrichment.new(m.id,
                layers: ["spring"],
                attributes: %{"spring" => Map.put(Map.get(views, m.id, %{}), "roles", roles)}
              )

      class_enrichment ++ method_enrichments
    end)
  end

  @publishers ~w(reactor.core.publisher.Mono reactor.core.publisher.Flux
                 org.reactivestreams.Publisher)

  # The methods whose publisher Spring subscribes to (`SdmapReach.Results`): those that
  # answer requests, and those that listen to its events.
  defp subscribed(java, classes, handlers, event_links) do
    called = for %{type: "listens", from: from} <- event_links, into: handlers, do: from

    for class <- classes,
        method <- Java.methods(java, class),
        method.id in called and method.attributes["returns"] in @publishers,
        do: Enrichment.new(method.id, attributes: %{"result_used" => true})
  end

  defp method_roles(java, method, ids) do
    [
      {"handler", MapSet.member?(ids.handler, method.id)},
      {"listener", MapSet.member?(ids.listener, method.id)},
      {"client", MapSet.member?(ids.client, method.id)},
      {"scheduled", Beans.schedules(java, method) != []},
      {"bean", Beans.bean_method?(java, method)}
    ]
    |> Enum.filter(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  defp compact(map) do
    map |> Enum.reject(fn {_, v} -> is_nil(v) or v == [] end) |> Map.new()
  end
end
