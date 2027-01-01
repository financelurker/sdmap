# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.KafkaContainers do
  @moduledoc """
  What the code gives the containers that run Kafka listeners: a listener
  that no annotation declares, which records a listener gets, and what happens to a
  record whose listener throws.

  **Listeners.** The object given to `setMessageListener` or
  `setupMessageListener` listens on the topics of the `ContainerProperties`,
  or of the `createContainer`, that it is set for:

      var p = new ContainerProperties("orders");
      p.setMessageListener((MessageListener<String, String>) r -> save(r));

  **Filters.** A `RecordFilterStrategy` keeps records from a listener: the bean
  that `filter` of its `@KafkaListener` names, else that of its factory
  (`setRecordFilterStrategy`). Spring Boot's own factory, and one that Boot
  configures, take the only one among the beans that is for any record: not a
  `RecordFilterStrategy<String, Order>`.

  **Errors.** A listener that throws hands its record to

    * the error handler of its factory (`setCommonErrorHandler`, and
      `setErrorHandler` and `setBatchErrorHandler` of older versions). Spring
      Boot's own factory, and one that Boot configures, take the only error
      handler among the beans;
    * the bean that `errorHandler` of its `@KafkaListener` names.

  Of a class of the library, such as `DefaultErrorHandler`, what it is
  created with counts: code of the application runs, and a
  `DeadLetterPublishingRecoverer` sends the record to another topic: the one
  that its function returns (`new TopicPartition(r.topic() + ".failed", 0)`), else
  that of the listener with a suffix, which depends on the version of Spring
  for Apache Kafka (`.DLT` before 3.3, `-dlt` since).

  Where an object comes from is read in the `control_flow`: made in the
  method, by a method of the application, or a bean in a parameter or field.
  """

  alias SdmapJavaArchive.Addresses
  alias SdmapJavaFlow.{Injection, Stereotypes}
  alias SdmapSdk.ControlFlow
  alias SdmapSpring.{Beans, CodeValues, Java, MessagingSetup, Registrations}

  @package "org.springframework.kafka.listener."
  @recoverer @package <> "DeadLetterPublishingRecoverer"
  @properties @package <> "ContainerProperties"
  @listener "org.springframework.kafka.annotation.KafkaListener"
  @retried for a <- ~w(RetryableTopic DltHandler),
               do: "org.springframework.kafka.annotation." <> a
  @partition "org.apache.kafka.common.TopicPartition"
  @record_topic {"org.apache.kafka.clients.consumer.ConsumerRecord", "topic"}

  @factory ~r/^org\.springframework\.kafka\.config\.\w*ContainerFactory$/
  @handles ~r/^org\.springframework\.kafka\.config\.\w+#set(Common|Batch)?ErrorHandler\(/
  @filters ~r/^org\.springframework\.kafka\.config\.\w+#setRecordFilterStrategy\(/
  @filter ~r/^org\.springframework\.kafka\.listener\.adapter\.RecordFilterStrategy$/
  @configured ~r/^org\.springframework\.boot\.\S*KafkaListenerContainerFactoryConfigurer#configure\(/
  @listens ~r/^org\.springframework\.kafka\.listener\.\w+#set(up)?MessageListener\(/
  @creates ~r/^org\.springframework\.kafka\.config\.\w+#createContainer\(/
  @error_handler ~r/^org\.springframework\.kafka\.listener\.(?!KafkaListener)\w*ErrorHandler$/

  # The methods of the interfaces of a recoverer and of an error handler, with
  # their numbers of parameters.
  @recovers [{"accept", 2}, {"accept", 3}, {"handleOne", 4}, {"handleRecord", 4}] ++
              [{"handleRemaining", 4}, {"handleBatch", 5}, {"handleOtherException", 4}] ++
              [{"handle", 2}, {"handle", 3}, {"handle", 4}, {"handle", 5}]
  @answers for n <- 2..4, do: {"handleError", n}

  # The calls that name the topics of a container.
  @topics [
    {@properties, "<init>"}
    | for(
        name <- ~w(ConcurrentKafkaListenerContainerFactory KafkaListenerContainerFactory
                   AbstractKafkaListenerContainerFactory),
        do: {"org.springframework.kafka.config." <> name, "createContainer"}
      )
  ]

  # How far the origin of an object is followed.
  @depth 8

  # Stands for the topic of the listener.
  @same "\0"

  @typedoc """
  What may keep a record from a listener (`filters`) and what happens when that
  throws: `runs`, both as `SdmapSpring.AnnotationCode` asks for methods, and the
  `topics` that the record is sent to, each as written, or `:unresolved`.
  """
  @type around :: %{
          filters: [SdmapSpring.AnnotationCode.what()],
          runs: [SdmapSpring.AnnotationCode.what()],
          topics: [SdmapSpring.Messaging.channel() | :unresolved]
        }

  @doc """
  The listeners that code gives to a container, as
  `SdmapSpring.Messaging.listeners/2` has them.
  """
  @spec listeners(Java.t(), [SdmapSdk.Element.t()], CodeValues.context()) ::
          [SdmapSpring.Messaging.listener()]
  def listeners(java, classes, code) do
    given =
      for class <- classes,
          m <- Java.methods(java, class),
          nodes = nodes(m),
          %{"kind" => "call", "method" => @package <> _ = key} = node <- nodes,
          key =~ @listens,
          at = topics_at(node["on"], List.to_tuple(m.attributes["control_flow"]["nodes"])),
          at != nil,
          do: {m, node, at}

    ctx = if given != [], do: context(java, classes)

    for {m, node, at} <- given,
        {:code, name} <- objects(ctx, m, hd(node["from"])),
        listener <- listening(java, name),
        topic <- texts(code, m, topics_in(code, m, at), &CodeValues.field_text(code, &1)),
        is_binary(topic),
        uniq: true,
        do: {"kafka", topic, listener}
  end

  # The method that runs for a record: the lambda, or that of the class.
  defp listening(java, name) do
    case java.types[name] do
      nil -> List.wrap(Java.method(java, name))
      class -> Enum.filter(Java.methods(java, class), &message?/1)
    end
  end

  defp message?(m),
    do: Java.method_name(m) == "onMessage" and "bridge" not in (m.attributes["access"] || [])

  # The node that names the topics of a container or its properties.
  defp topics_at(%{"node" => i}, nodes) do
    case elem(nodes, i) do
      %{"kind" => "create", "class" => @properties} ->
        i

      %{"kind" => "create", "from" => [_, properties | _]} ->
        topics_at(properties, nodes)

      %{"kind" => "call", "method" => method, "on" => on} ->
        cond do
          method =~ @creates -> i
          method =~ "#getContainerProperties(" -> topics_at(on, nodes)
          true -> nil
        end

      _ ->
        nil
    end
  end

  defp topics_at(_value, _nodes), do: nil

  # The values of the topics at a node: an array of names.
  defp topics_in(code, m, at) do
    for site <- sites(code, m, @topics),
        match?({_line, ^at}, Java.call_place(m, site)),
        {:array, values} <- site.details,
        value <- values,
        do: value
  end

  @doc """
  What the containers do around each of the `listeners`, by the id of its method;
  `version` is that of Spring for Apache Kafka (`version/1`).
  """
  @spec around(
          Java.t(),
          [SdmapSdk.Element.t()],
          [SdmapSpring.Messaging.listener()],
          CodeValues.context(),
          {non_neg_integer(), non_neg_integer()} | nil
        ) :: %{String.t() => around()}
  def around(java, classes, listeners, code, version) do
    case Enum.filter(listeners, &(elem(&1, 0) == "kafka")) do
      [] -> %{}
      listeners -> around_each(context(java, classes), listeners, code, version)
    end
  end

  defp around_each(%{java: java} = ctx, listeners, code, version) do
    boot = %{
      failed: ctx |> only(@error_handler) |> found(ctx),
      filters: ctx |> only(@filter, &any_records?(&1, java)) |> found(ctx)
    }

    of_factory =
      for %{method: %{} = m, type: type} = bean <- ctx.beans, type =~ @factory, into: %{} do
        found = Enum.flat_map(nodes(m), &handlers(ctx, m, &1, boot))
        {bean.bean, %{failed: told(found, ctx, code, version), filters: filters(ctx, m, boot)}}
      end

    boot = %{boot | failed: told(boot.failed, ctx, code, version)}

    for {method, listened} <-
          Enum.group_by(listeners, &elem(&1, 2)),
        factory =
          Map.get(of_factory, MessagingSetup.factory_of(java, "kafka", method), boot),
        {runs, topics} = failed(java, method, factory),
        named =
          for(
            what <- named(ctx, method, "errorHandler"),
            {name, n} <- @answers,
            do: {:class, what, name, n}
          ),
        filters = given(named(ctx, method, "filter"), factory.filters),
        [filters, runs, topics, named] != [[], [], [], []],
        into: %{} do
      channels = for {_system, channel, _method} <- listened, do: channel

      {method.id,
       %{
         filters: for({:code, name} <- filters, do: {:class, name, "filter", 1}),
         runs: named ++ runs,
         topics: for(t <- topics, c <- channels, uniq: true, do: of(t, c))
       }}
    end
  end

  # Spring retries a listener with `@RetryableTopic` without the handler of the factory.
  defp failed(java, method, factory) do
    annotations = Java.annotations(method) ++ Java.annotations(java.by_id[method.parent])

    if Enum.any?(@retried, &Java.has?(java, annotations, &1)),
      do: {[], []},
      else: factory.failed
  end

  defp given([], filters), do: filters
  defp given(named, _filters), do: for(name <- named, do: {:code, name})

  # The filters that a method gives a factory: the last one counts.
  defp filters(ctx, m, boot) do
    Enum.reduce(nodes(m), [], fn node, found ->
      cond do
        calls?(node, @configured) -> boot.filters
        calls?(node, @filters) -> objects(ctx, m, hd(node["from"]))
        true -> found
      end
    end)
  end

  # The error handlers that a call gives a factory; `boot` is what Spring Boot takes.
  defp handlers(ctx, m, node, boot) do
    cond do
      calls?(node, @configured) -> boot.failed
      calls?(node, @handles) -> objects(ctx, m, hd(node["from"]))
      true -> []
    end
  end

  # What an error handler does, as the methods that it asks for and the topics.
  defp told(found, ctx, code, version) do
    {for({:code, name} <- found, {method, n} <- @recovers, do: {:class, name, method, n}),
     found
     |> Enum.flat_map(&dead(&1, ctx, code, version))
     |> Enum.uniq()}
  end

  # The topics of a DeadLetterPublishingRecoverer, with `@same` for the listener's.
  defp dead({:dead, m, node}, ctx, code, version) do
    chosen =
      for value <- node["from"] || [],
          {:code, name} <- objects(ctx, m, value),
          function = Java.method(ctx.java, name),
          function != nil,
          do: function

    case {chosen, version} do
      {[], nil} -> [:unresolved]
      {[], version} -> [@same <> if(version < {3, 3}, do: ".DLT", else: "-dlt")]
      {chosen, _version} -> Enum.flat_map(chosen, &chosen(&1, code))
    end
  end

  defp dead(_code, _ctx, _values, _version), do: []

  defp chosen(function, code) do
    values =
      for site <- sites(code, function, [{@partition, "<init>"}]),
          do: hd(site.arguments)

    same = fn {class, name, _} = member ->
      if {class, name} == @record_topic, do: @same, else: CodeValues.field_text(code, member)
    end

    case texts(code, function, values, same) do
      [] -> [:unresolved]
      topics -> topics
    end
  end

  defp of(:unresolved, _channel), do: :unresolved
  defp of(_topic, {:pattern, _regex}), do: :unresolved
  defp of(topic, channel), do: String.replace(topic, @same, channel)

  # The bean that a member of the annotation of the listener names.
  defp named(ctx, method, member) do
    for a <- Java.annotations(method),
        a["type"] == @listener,
        name = Java.string(a, member),
        bean <- Map.get(ctx.by_name, name, []),
        {:code, found} <- found([bean], ctx),
        do: found
  end

  # What Spring Boot takes: the only one of a type among the beans.
  defp only(ctx, pattern, for? \\ fn _ -> true end) do
    fits? = fn type -> type != nil and type =~ pattern end

    beans = Enum.filter(ctx.beans, &(Enum.any?(fits(&1.type, ctx.java), fits?) and for?.(&1)))

    case beans do
      [only] -> [only]
      _ -> []
    end
  end

  # Whether a filter names no type of its records but `Object`.
  defp any_records?(%{method: m, type: type}, java) do
    declared =
      if m,
        do: List.wrap(m.attributes["generic_returns"]),
        else: Enum.flat_map(hierarchy(java, type), &(&1.attributes["generic_interfaces"] || []))

    declared
    |> Enum.filter(&(&1 =~ ~r/RecordFilterStrategy</))
    |> Enum.all?(&(&1 =~ ~r/<(java\.lang\.Object|\?), (java\.lang\.Object|\?)>$/))
  end

  ## Texts

  defp sites(code, method, calls), do: CodeValues.sites(code, [method], calls)[method.id] || []

  # The texts of values, also those that callers decide, where `member` says what
  # a field or property holds; `:unresolved` for one without any constant part.
  defp texts(code, method, values, member) do
    read = fn _kind, value -> [Addresses.render(value, member)] end

    for {_kind, _place, _at, text} <-
          CodeValues.placed(code, Enum.map(values, &{:topic, {method, {nil, nil}, &1}}), read),
        uniq: true,
        do: if(String.replace(text, ~r/\{\}|[.:_-]/, "") == "", do: :unresolved, else: text)
  end

  ## Where an object comes from

  # The beans that `@Bean` methods make and the components.
  defp context(java, classes) do
    made =
      for class <- classes,
          m <- Java.methods(java, class),
          Beans.bean_method?(java, m),
          do: %{
            bean: Registrations.bean_name(m),
            type: m.attributes["returns"],
            method: m,
            primary: Injection.primary?(java, m)
          }

    components =
      for class <- classes,
          Beans.stereotypes(java, class) != [],
          do: %{
            bean: Stereotypes.bean_name(java, class),
            type: class.key,
            method: nil,
            primary: Injection.primary?(java, class)
          }

    beans = made ++ components
    of_type = for bean <- beans, type <- fits(bean.type, java), do: {type, bean}

    %{
      java: java,
      beans: beans,
      by_name: Enum.group_by(beans, & &1.bean),
      of_type:
        of_type
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Map.new(fn {type, beans} -> {type, candidates(beans)} end)
    }
  end

  # Of several beans of a type, only one that is named or primary is injected, so
  # two stand for the rest.
  defp candidates(beans) do
    primary = beans |> Enum.filter(& &1.primary) |> Enum.take(2)
    %{some: Enum.uniq(primary ++ Enum.take(beans, 2)), by_name: Enum.group_by(beans, & &1.bean)}
  end

  # The types of the points that take a bean of a type. Of the types of the
  # library, the wider ones that it calls it by (`CommonErrorHandler`) count too.
  defp fits(type, java) do
    wider =
      cond do
        type == @recoverer ->
          for(a <- ["", "Aware"], do: @package <> "Consumer#{a}RecordRecoverer")

        type != nil and type =~ @error_handler ->
          [@package <> "CommonErrorHandler"]

        true ->
          []
      end

    own =
      for %{attributes: a} <- hierarchy(java, type),
          @package <> _ = above <- [a["super"] | a["interfaces"] || []],
          do: above

    Enum.uniq([type | wider ++ own])
  end

  defp hierarchy(java, type),
    do: if(class = java.types[type], do: Java.hierarchy(java, class), else: [])

  defp found(beans, ctx), do: Enum.flat_map(beans, &bean(&1, ctx, 0))

  defp bean(%{method: nil, type: class}, _ctx, _depth), do: [{:code, class}]
  defp bean(%{method: m}, ctx, depth), do: returned(ctx, m, depth)

  # The code of the application, and the recoverers that send to a topic, that
  # a value of a method stands for, or that it is created with.
  defp objects(ctx, method, value, depth \\ 0)
  defp objects(_ctx, _method, _value, depth) when depth > @depth, do: []

  defp objects(ctx, method, %{"one_of" => values}, depth),
    do: Enum.flat_map(values, &objects(ctx, method, &1, depth + 1))

  defp objects(ctx, method, %{"node" => i}, depth) do
    case Enum.at(method.attributes["control_flow"]["nodes"], i) do
      %{"kind" => "create"} = node -> created(ctx, method, node, depth)
      %{"kind" => "call", "lambda" => true, "method" => key} -> [{:code, key}]
      %{"kind" => "call", "method" => key} -> returned(ctx, Java.method(ctx.java, key), depth)
      _ -> []
    end
  end

  defp objects(ctx, method, %{"parameter" => p}, depth) do
    a = method.attributes
    at = &Enum.at(a[&1] || [], p)

    injected(ctx, depth, %{
      "name" => at.("parameter_names"),
      "type" => at.("parameters"),
      "annotations" => at.("parameter_annotations") || []
    })
  end

  defp objects(ctx, method, %{"field" => name}, depth) do
    case ctx.java |> Java.fields(ctx.java.by_id[method.parent]) |> Map.get(name) do
      nil -> []
      field -> injected(ctx, depth, field)
    end
  end

  defp objects(_ctx, _method, _value, _depth), do: []

  defp created(_ctx, method, %{"class" => @recoverer} = node, _depth), do: [{:dead, method, node}]

  defp created(ctx, method, %{"class" => class} = node, depth) do
    if is_map_key(ctx.java.types, class),
      do: [{:code, class}],
      else: Enum.flat_map(node["from"] || [], &objects(ctx, method, &1, depth + 1))
  end

  defp returned(_ctx, nil, _depth), do: []

  defp returned(ctx, method, depth) do
    for %{"kind" => "return", "value" => value} <- nodes(method),
        found <- objects(ctx, method, value, depth + 1),
        do: found
  end

  # The bean in a field or parameter.
  defp injected(ctx, depth, point) do
    %{some: some, by_name: by_name} =
      Map.get(ctx.of_type, point["type"], %{some: [], by_name: %{}})

    named = [Injection.qualifier(point["annotations"]), point["name"]]
    beans = Enum.uniq(some ++ Enum.flat_map(named, &Map.get(by_name, &1, [])))
    names = Registrations.injected(beans, point, fn _type, _own -> true end)
    for b <- beans, b.bean in names, found <- bean(b, ctx, depth + 1), do: found
  end

  defp nodes(method), do: ControlFlow.nodes(method.attributes["control_flow"])

  defp calls?(%{"kind" => "call", "method" => "org.springframework." <> _ = key}, pattern),
    do: key =~ pattern

  defp calls?(_node, _pattern), do: false
end
