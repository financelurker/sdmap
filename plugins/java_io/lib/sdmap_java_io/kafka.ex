# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.Kafka do
  @moduledoc """
  Analyzer `java_kafka`: the topics that code sends to and listens on with the
  clients of Apache Kafka itself, as `channel` contracts of the technology
  [`kafka`](../../../../spec/docs/technologies/kafka.md).

      producer.send(new ProducerRecord<>("orders", json)); // publishes orders

      consumer.subscribe(List.of("orders"));
      while (true)
        for (var record : consumer.poll(second)) store(record); // listens

  The topic is read from the bytecode and followed through the methods of the
  artifact (`SdmapJavaFlow.Texts`), with the settings that its placeholders
  name. The method that works with what `poll` gives `listens` on each topic that
  its consumer gets with `subscribe` or `assign` (`SdmapJavaFlow.Queues.clients/3`).
  What it does before it polls does not belong to the message: `calls` and
  `uses` of the link name the rest.

  The namespace is the cluster that the class names as `bootstrap.servers`, else
  the only one that the application names, in code or as the setting of Spring
  Boot, else `null`.

  A topic without a constant part, and one of a `subscribe` with a pattern or
  with a collection that comes from elsewhere, gives the warning
  `unresolved_channel`.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.{ClassFile, Zip}
  alias SdmapJavaFlow.{CallPlaces, Queues, Texts}
  alias SdmapJavaIo.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, ControlFlow, Diagnostic, Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpringConfig.{Kafka, Values}

  @clients "org.apache.kafka.clients."
  @consumer %{
    package: @clients <> "consumer.",
    made: ~r/^org\.apache\.kafka\.clients\.consumer\.KafkaConsumer$/,
    on: ~r/^org\.apache\.kafka\.clients\.consumer\.(Kafka)?Consumer#/,
    takes: ~r/#poll\(/
  }
  @sends for c <- ~w(KafkaProducer Producer), do: {@clients <> "producer." <> c, "send"}
  @subscribes for c <- ~w(KafkaConsumer Consumer),
                  name <- ~w(subscribe assign),
                  do: {@clients <> "consumer." <> c, name}
  @puts for {class, name} <- [
              {"Properties", "put"},
              {"Properties", "setProperty"},
              {"Map", "put"},
              {"HashMap", "put"},
              {"Map", "of"}
            ],
            do: {"java.util." <> class, name}
  @takes MapSet.new(@sends ++ @subscribes ++ @puts)
  @servers "bootstrap.servers"

  @impl true
  def type, do: "java_kafka"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides, do: ["channel:kafka", "listens:kafka", "publishes:kafka"]

  @doc """
  Reads the methods, the topics found so far, and what the methods use. Queues
  are missing here: `java_queue` waits for this analyzer.
  """
  @impl true
  def reads,
    do:
      ~w(artifact calls channel:kafka function library publishes:amqp publishes:jms) ++
        ~w(publishes:spring_event reads reads_resource requests unit writes)

  @doc "Applies if a method calls a client of Kafka."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &(uses(&1) != []))

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the java_kafka analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    clients =
      input.elements
      |> Enum.filter(&(&1.type == "function"))
      |> Queues.clients(input.links, @consumer)

    callers =
      input.links |> Enum.filter(&(&1.type == "calls")) |> Enum.group_by(& &1.to, & &1.from)

    jars = for source <- input.sources, source.type == "jar", do: source.id

    using =
      for artifact <- Enum.sort_by(input.elements, & &1.id),
          artifact.type == "artifact" and artifact.source in jars,
          classes = Analyzer.own_classes(input.elements, artifact),
          using = for({key, class} <- classes, uses?(class), do: {key, class}),
          using != [],
          do: {artifact, Enum.sort(using), classes}

    applications =
      using |> Enum.map(&elem(&1, 0)) |> Values.applications(input.elements, input.read)

    found =
      for {artifact, using, classes} <- using do
        bundling = Map.get(applications, artifact.source, [])
        found(artifact, using, classes, input, {by_id, callers}, bundling)
      end

    topics = found |> Enum.flat_map(& &1.topics) |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    heard = heard(clients, topics)
    sent = Enum.flat_map(found, & &1.sent)

    elements =
      for {channel, _} <- heard ++ sent, not is_map_key(by_id, channel.id), do: channel

    publishes = publishes(sent)

    {:ok,
     %Contribution{
       elements: elements |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id),
       links: publishes ++ listens(heard, publishes, by_id, input),
       diagnostics: found |> Enum.flat_map(& &1.diagnostics) |> Enum.uniq()
     }}
  end

  # The nodes of a method that call a client.
  defp uses(%{type: "function"} = method) do
    for %{"kind" => "call", "method" => @clients <> _} = node <-
          ControlFlow.nodes(method.attributes["control_flow"]),
        do: node
  end

  defp uses(_element), do: []

  defp servers?(method) do
    Enum.any?(ControlFlow.nodes(method.attributes["control_flow"]), fn node ->
      Enum.any?(List.wrap(node["from"]), &match?(%{"constant" => "\"" <> @servers <> "\""}, &1))
    end)
  end

  defp uses?(%{methods: methods}),
    do: Enum.any?(methods, fn {_, method} -> uses(method) != [] or servers?(method) end)

  # ---- What the code of an artifact names ----

  # The topics that it sends to (`sent`: the channel and `{method, place}`) and
  # those of its consumers (`topics`: the place of the call and the channel).
  defp found(artifact, using, classes, input, {by_id, callers}, applications) do
    with prefix when is_binary(prefix) <- Zip.classpath_root(artifact.attributes["layout"]),
         {:ok, bytes} <- input.read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes) do
      archive = %{
        bytes: bytes,
        entries: Map.new(entries, &{&1.name, &1}),
        prefix: prefix,
        by_id: by_id,
        classes: classes
      }

      texts = Analyzer.texts(archive, callers, &(Analyzer.field_text(archive, &1) != nil))
      archive = Map.put(archive, :texts, texts)

      calls =
        for {key, %{methods: methods}} <- using,
            {:ok, bytes} <- [Analyzer.class_bytes(archive, key)],
            {:ok, parsed} <- [ClassFile.parse(bytes, addresses: @takes)],
            m <- parsed.methods,
            method = methods["#{key}##{m.name}#{m.descriptor}"],
            method != nil,
            places = CallPlaces.read(method),
            site <- Texts.sites(texts, method, m),
            at = CallPlaces.place(places, site),
            {kind, value} <- named(site, method, at),
            do: {kind, {method, at, value}}

      values = Values.read_archive(bytes, entries, prefix, applications)
      told(artifact, Texts.placed(texts, calls, &text(archive, &1, &2)), values)
    else
      _ -> %{sent: [], topics: [], diagnostics: []}
    end
  end

  defp text(archive, _kind, value), do: [Analyzer.text(archive, value)]

  # What a call names: a topic that it sends to, those of a consumer, or servers.
  defp named(%{call: {class, name, _}, arguments: arguments} = site, method, {_line, node}) do
    cond do
      {class, name} in @sends ->
        [{:send, hd(arguments) || [:unknown]}]

      {class, name} in @subscribes ->
        for topic <- topics(hd(site.details)), do: {{:topic, method.id, node}, topic}

      true ->
        for [[{:text, @servers}], value] <- Enum.chunk_every(arguments, 2),
            do: {{:servers, class(method)}, value || [:unknown]}
    end
  end

  defp topics({:array, topics}), do: topics
  defp topics(_collection), do: [[:unknown]]

  defp class(method), do: method.key |> String.split("#") |> hd()

  defp told(artifact, placed, values) do
    servers =
      for({{:servers, class}, _, _, text} <- placed, uniq: true, do: {class, text})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    {open, named} =
      placed
      |> Enum.reject(&match?({{:servers, _}, _, _, _}, &1))
      |> Enum.split_with(fn {_, _, _, text} -> String.replace(text, "{}", "") == "" end)

    channels =
      for {kind, method, at, text} <- named,
          channel <- channels(artifact, values, text, Map.get(servers, class(method)), servers),
          do: {kind, method, at, channel}

    %{
      sent: for({:send, method, at, channel} <- channels, do: {channel, {method, at}}),
      topics:
        for({{:topic, id, node}, _, at, channel} <- channels, do: {{id, node}, {channel, at}}),
      diagnostics: for({_, method, at, _} <- open, do: unresolved(method, elem(at, 0)))
    }
  end

  # The channels of a topic, over the profiles of the configuration.
  defp channels(artifact, values, text, own, servers) do
    found =
      for profile <- Values.profiles(values) do
        {topic, from} = topic(values, profile, text)
        {cluster, cluster_from} = cluster(values, profile, own, servers)

        {{cluster, topic},
         Values.resolved_from("address", from) ++ Values.resolved_from("namespace", cluster_from)}
      end

    for {{cluster, topic}, from} <-
          found |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> Enum.sort(),
        do: channel(artifact, cluster, topic, List.flatten(from))
  end

  defp topic(values, profile, text) do
    case Values.resolve_profile(values, profile, text) do
      {:ok, topic, sources} -> {String.trim(topic), sources}
      {:error, _} -> {text, []}
    end
  end

  defp cluster(values, profile, [_ | _] = own, _servers),
    do: only(for text <- own, do: named_cluster(values, profile, text))

  defp cluster(values, profile, nil, servers) do
    setting = with {nil, _} <- Kafka.cluster(values, profile), do: nil
    code = for {_class, texts} <- servers, text <- texts, do: named_cluster(values, profile, text)
    only(List.wrap(setting) ++ code)
  end

  # What the code computes names no cluster.
  defp named_cluster(values, profile, text),
    do: if(text =~ "{}", do: {nil, []}, else: Kafka.cluster(values, profile, text))

  defp only(clusters) do
    case Enum.uniq_by(clusters, &elem(&1, 0)) do
      [{cluster, _}] -> {cluster, Enum.flat_map(clusters, &elem(&1, 1))}
      _ -> {nil, []}
    end
  end

  defp channel(artifact, cluster, topic, from) do
    contract = %{
      "contract" => Contract.attribute("message", "kafka", cluster, topic),
      "kafka" => %{"topic" => topic}
    }

    from =
      from |> Enum.uniq() |> Enum.sort_by(&{&1["part"], &1["key"], &1["file"], &1["profile"]})

    Element.new("channel", artifact.source, Contract.key("kafka", cluster, topic),
      name: topic,
      parent: artifact.id,
      layers: ["messaging"],
      attributes: if(from == [], do: contract, else: Map.put(contract, "resolved_from", from))
    )
  end

  defp unresolved(method, line) do
    at = if line, do: " (line #{line})", else: ""

    Diagnostic.warning(
      :unresolved_channel,
      "#{method.key}#{at}: the topic of a Kafka client has no constant part, so its channel is not known",
      %{"source" => method.source, "item" => "artifact", "element" => method.id}
    )
  end

  # ---- The links ----

  defp publishes(sent) do
    sent
    |> Enum.group_by(fn {channel, {method, _at}} -> {method.id, channel.id} end, &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {{from, to}, [{method, _} | _] = places} ->
      Link.new(
        "publishes",
        from,
        to,
        Texts.put_places(%{}, Enum.map(places, &elem(&1, 1)), method)
      )
    end)
  end

  # The channels of each consumer, with who works with its records.
  defp heard(clients, topics) do
    for(
      %{takes: takes, calls: calls} <- clients,
      use <- calls,
      node <- use.nodes,
      {channel, at} <- Map.get(topics, {use.method, node}, []),
      sure = use.sure and tuple_size(at) == 2,
      do: {channel, for(take <- takes, do: %{take | sure: take.sure and sure})}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort_by(&elem(&1, 0).id)
    |> Enum.map(fn {channel, takes} ->
      {channel, %{takes: takes |> List.flatten() |> Queues.join()}}
    end)
  end

  # What a listener puts into a queue follows from its message, too, and is
  # linked only after this analyzer.
  defp listens(heard, publishes, by_id, input) do
    takers = for {_channel, uses} <- heard, take <- uses.takes, uniq: true, do: by_id[take.method]
    puts = if Queues.any?(takers), do: SdmapJavaIo.Queues.publishes(input), else: []
    SdmapJavaIo.Queues.listens(heard, puts ++ publishes ++ input.links, by_id, input.elements)
  end
end
