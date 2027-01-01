# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.Queues do
  @moduledoc """
  Analyzer `java_queue`: the queues over which threads of an application hand
  objects to each other, as `channel` contracts of the technology
  [`queue`](../../../../spec/docs/technologies/queue.md).

      waiting.put(order);                    // publishes OrderController.waiting
      while (true) pack(waiting.take());     // listens

  `SdmapJavaFlow.Queues` finds them. A method that puts objects in
  `publishes`, the one that works with what is taken `listens`; where one of
  several queues or one of several methods is meant, only possibly
  (`runs: possible`, or `heuristic` for a listener).

  Of the method that listens, only what may run after it took an object
  belongs to the message: `calls` and `uses` of its link name that. What a
  thread does once before its loop is left out.

  Where too many queues are possible, the method gets the note `open_queue`.

  A sink of Reactor, through which code hands elements to the functions of a
  `Flux` or `Mono`, is a channel of the technology
  [`reactor`](../../../../spec/docs/technologies/reactor.md):

      sink.asFlux().subscribe(this::pack);   // pack listens on OrderController.sink
      sink.tryEmitNext(order);               // publishes, and pack runs at once
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.Unreadable
  alias SdmapJavaFlow.Queues
  alias SdmapReach.Origins
  alias SdmapSdk.{Analyzer.Contribution, ClassName, ControlFlow, Element, Enrichment, Link, Ui}
  alias SdmapSpec.Contract

  @effects ~w(publishes reads reads_resource requests writes)

  @impl true
  def type, do: "java_queue"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do:
      for(kind <- ~w(channel listens publishes), of <- ~w(queue reactor), do: kind <> ":" <> of) ++
        ["function.diagnostics"]

  @doc "Reads the methods, and what the other analyzers found that they use."
  @impl true
  def reads, do: ["artifact", "calls", "function", "library", "unit" | @effects]

  @doc "Applies if a method makes or uses a queue made for several threads."
  @impl true
  def applies?(input), do: Queues.any?(input.elements)

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the java_queue analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input), do: Unreadable.analyze(input, &analyzed/1)

  defp analyzed(input) do
    {queues, sinks, open, methods} = found(input)
    publishes = publishes(queues ++ sinks, methods)
    links = publishes ++ input.links

    {:ok,
     %Contribution{
       elements: Enum.map(queues ++ sinks, &elem(&1, 0)),
       links:
         publishes ++
           listens(queues, links, methods, input.elements) ++ subscribed(sinks, links, methods),
       enrichments: notes(open, methods)
     }}
  end

  @doc "The `publishes` links to the queues, for what looks at the code before this analyzer."
  @spec publishes(SdmapSdk.Analyzer.Input.t()) :: [Link.t()]
  def publishes(input) do
    {queues, sinks, _open, methods} = found(input)
    publishes(queues ++ sinks, methods)
  end

  # The channels with the uses of their queues, what is open, and the methods.
  defp found(input) do
    methods = for %{type: "function"} = m <- input.elements, do: m
    %{queues: queues, open: open} = Queues.find(input.elements, input.links)
    sinks = Queues.sinks(input.elements, input.links)
    used? = queues ++ sinks ++ open != []
    methods = if used?, do: Map.new(methods, &{&1.id, &1}), else: %{}
    homes = homes(queues ++ sinks, methods, input.elements)

    channels = fn found, technology ->
      for queue <- found,
          {{home, namespace}, uses} <- applications(queue, methods, homes),
          do: {channel(technology, queue.name, home, namespace), uses}
    end

    {channels.(queues, "queue"), channels.(sinks, "reactor"), open, methods}
  end

  defp publishes(found, methods) do
    for {channel, uses} <- found,
        put <- uses.puts,
        attributes = if(put.sure, do: %{}, else: %{"runs" => "possible"}),
        do: Link.new("publishes", put.method, channel.id, placed(attributes, put, methods))
  end

  @doc """
  The `listens` links of the methods that take from each of the channels
  (`takes`), with those of `links` that follow from that; `methods` are the
  elements of the methods by id.
  """
  @spec listens(
          [{Element.t(), %{:takes => [Queues.use()], optional(atom()) => term()}}],
          [Link.t()],
          %{String.t() => Element.t()},
          [Element.t()]
        ) :: [Link.t()]
  def listens(found, links, methods, elements) do
    takers = for {_channel, uses} <- found, take <- uses.takes, into: %{}, do: {take.method, true}
    keys = Map.new(elements, &{&1.id, &1.key})

    links_of =
      links
      |> Enum.filter(&(is_map_key(takers, &1.from) and &1.type in ["calls" | @effects]))
      |> Enum.group_by(& &1.from)

    for {channel, uses} <- found, take <- uses.takes do
      attributes = if take.sure, do: %{}, else: %{"heuristic" => true}
      links = Map.get(links_of, take.method, [])
      attributes = Map.merge(attributes, following(take, methods[take.method], links, keys))
      Link.new("listens", take.method, channel.id, attributes)
    end
  end

  # The `listens` links to sinks: of the function, if it is the only one and gets
  # each element, else of the method that builds the chain, for its functions alone.
  defp subscribed(sinks, links, methods) do
    builders =
      for {_channel, uses} <- sinks, take <- uses.takes, into: %{}, do: {take.method, true}

    links_of =
      links
      |> Enum.filter(&(is_map_key(builders, &1.from) and &1.type in ["calls" | @effects]))
      |> Enum.group_by(& &1.from)

    for {channel, uses} <- sinks, take <- uses.takes do
      attributes = if take.sure, do: %{}, else: %{"heuristic" => true}

      attributes =
        if take.synchronous, do: Map.put(attributes, "synchronous", true), else: attributes

      own = for l <- Map.get(links_of, take.method, []), l.to != channel.id, do: l

      case {take.each, handed(take, own, methods)} do
        {true, {[one], []}} ->
          Link.new("listens", one, channel.id, attributes)

        {_each, {calls, uses}} ->
          named = %{"calls" => %{take.method => calls}, "uses" => %{take.method => uses}}
          Link.new("listens", take.method, channel.id, Map.merge(attributes, named))
      end
    end
  end

  # The methods that the functions of a chain are, and the contracts that they use.
  defp handed(take, links, methods) do
    nodes = List.to_tuple(nodes(methods[take.method]))
    keys = for i <- take.functions, into: %{}, do: {elem(nodes, i)["method"], true}
    {calls, uses} = Enum.split_with(links, &(&1.type == "calls"))
    at = take.nodes ++ take.functions

    calls = for l <- calls, is_map_key(methods, l.to), is_map_key(keys, methods[l.to].key), do: l
    uses = for l <- uses, Enum.any?(l.attributes["nodes"] || [], &(&1 in at)), do: l
    ids = fn links -> links |> Enum.map(& &1.to) |> Enum.uniq() |> Enum.sort() end
    {ids.(calls), ids.(uses)}
  end

  # ---- The applications that a queue belongs to ----

  # The applications of each source with a method that uses a queue.
  defp homes(queues, methods, elements) do
    sources =
      for queue <- queues,
          use <- queue.puts ++ queue.takes,
          into: MapSet.new(),
          do: methods[use.method].source

    artifacts = for %{type: "artifact"} = e <- elements, e.source in sources, do: e
    SdmapSql.homes_by_source(artifacts, elements)
  end

  # A module that several applications bundle has a queue in each of them, for
  # the methods that run there.
  defp applications(queue, methods, homes) do
    homes_of = &Map.get(homes, methods[&1.method].source, [])
    all = (queue.puts ++ queue.takes) |> Enum.flat_map(homes_of) |> Enum.uniq()
    own = &Enum.filter(&1, fn use -> &2 in homes_of.(use) end)

    found =
      for home <- all,
          uses = %{puts: own.(queue.puts, home), takes: own.(queue.takes, home)},
          uses.puts != [] and uses.takes != [],
          do: {home, uses}

    # Else the map does not show that they run together: that of who puts.
    if found == [], do: Enum.map(Enum.take(all, 1), &{&1, queue}), else: found
  end

  defp channel(technology, name, home, namespace) do
    shown = name |> String.split(".") |> List.last() |> ClassName.dotted()

    Element.new("channel", home.source, Contract.key(technology, namespace, name),
      name: String.replace(shown, "#", "."),
      parent: home.id,
      layers: ["messaging"],
      attributes: %{"contract" => Contract.attribute("message", technology, namespace, name)}
    )
  end

  defp placed(attributes, use, methods) do
    nodes = nodes(methods[use.method])
    Link.put_places(attributes, for(i <- use.nodes, do: {Enum.at(nodes, i)["line"], i}))
  end

  defp nodes(method), do: method.attributes["control_flow"]["nodes"]

  # ---- What belongs to the message ----

  # The `calls` and `uses` of the link of a method that listens, where it
  # does more before it takes an object than after.
  defp following(take, method, links, keys) do
    nodes = ControlFlow.numbered(method.attributes["control_flow"])
    after? = later(take.nodes, method.attributes["control_flow"], nodes)
    named = for {node, i} <- nodes, key <- called(node), do: {key, i}
    named = Enum.group_by(named, &elem(&1, 0), &elem(&1, 1))

    {calls, uses} = Enum.split_with(links, &(&1.type == "calls"))

    %{}
    |> narrowed("calls", method, calls, &(named[keys[&1.to]] || []), after?)
    |> narrowed("uses", method, uses, &(&1.attributes["nodes"] || []), after?)
  end

  # What no node shows may run at any time.
  defp narrowed(attributes, name, method, links, nodes_of, after?) do
    {kept, left} =
      Enum.split_with(links, fn link ->
        nodes = nodes_of.(link)
        nodes == [] or Enum.any?(nodes, &is_map_key(after?, &1))
      end)

    ids = fn links -> links |> Enum.map(& &1.to) |> Enum.uniq() |> Enum.sort() end

    if ids.(left) -- ids.(kept) == [],
      do: attributes,
      else: Map.put(attributes, name, %{method.id => ids.(kept)})
  end

  defp called(node), do: Enum.filter([node["method"] | List.wrap(node["handed"])], &is_binary/1)

  # The nodes that may run after one of `taken`, and the lambdas made before
  # that one of them uses.
  defp later(taken, flow, nodes) do
    edges = for %{"from" => from, "to" => to} <- flow["edges"] || [], do: {from, to}

    handlers =
      for %{"handler" => to, "nodes" => within} <- flow["regions"] || [],
          from <- within,
          do: {from, to}

    next = Enum.group_by(edges ++ handlers, &elem(&1, 0), &elem(&1, 1))
    after? = Origins.leading(Enum.flat_map(taken, &Map.get(next, &1, [])), next)

    lambdas =
      for {%{"lambda" => _}, i} <- nodes, not is_map_key(after?, i), into: %{}, do: {i, true}

    for {node, i} <- nodes,
        lambdas != %{} and is_map_key(after?, i),
        value <- List.wrap(node["on"]) ++ List.wrap(node["from"]) ++ List.wrap(node["value"]),
        made <- made(value),
        is_map_key(lambdas, made),
        into: after?,
        do: {made, true}
  end

  defp made(%{"node" => i}), do: [i]
  defp made(%{"one_of" => values}), do: Enum.flat_map(values, &made/1)
  defp made(_value), do: []

  # ---- Notes ----

  defp notes(open, methods) do
    for {id, uses} <- Enum.group_by(open, & &1.method) do
      nodes = nodes(methods[id])

      notes =
        for use <- uses, i <- use.nodes do
          Ui.diagnostic("open_queue", type(),
            line: Enum.at(nodes, i)["line"],
            detail: "more than eight queues are possible here; which one is used is not known"
          )
        end

      Enrichment.new(id, attributes: %{"diagnostics" => Ui.diagnostics(notes)})
    end
  end
end
