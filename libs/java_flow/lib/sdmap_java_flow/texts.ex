# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Texts do
  @moduledoc """
  Finds the texts, such as a URL, a statement or a path, that Java code
  passes to a call, also where other methods decide them. It knows plain
  Java only: which call counts and what its text means is up to the
  analyzer that asks.

  `sites/3` gives the values at the calls of a method as it assembles them
  (`SdmapJavaArchive.TextFlow`), and `trace/3` follows the parts of such a
  value through the map:

    * one of several values (`eu ? a : b`) gives each of them;
    * a parameter has what each caller passes, also where the call names a
      method further up that the method overrides or implements, what a
      lambda captures, and each element of what `forEach` or `ifPresent`
      hands to a lambda or method reference;
    * the result of a method of the map is what it returns, with the
      arguments of the call in place of its parameters; of one without
      code, what the methods that implement it return;
    * a parameter that the configuration sets (`t:configured/0`), and what code
      asks it for (`env.getProperty("app.dir")`), is that setting;
    * a field that the configuration does not set has what the
      methods of its class and its super classes store there, as far as the
      code says what that is; else the field stays as it is. A text counts
      only for objects that can have it: `host.getName()` is not what
      `wrapper.setName("jsp")` sets, if no class is both a `Host` and a
      `Wrapper`. A field of a JPA entity stays as it is, since the database
      fills it. If several methods make the statements of a field
      (`context/7`), it stays as it is, too: which object has which of them is
      not known;
    * a field or parameter that Spring puts a bean into (`injected`) has what
      the `@Bean` method returns;
    * what is read of a constant of an enum (`Status.PAID.sql`) is what that
      constant is created with, where the code names it; else it is that of
      each constant;
    * an element of a collection is each of those that the code builds it
      from or adds to it, also in a field.

  Callers, results and fields are followed however deep they are. Each
  parameter, result and field is read once, for all that ask for it, so
  the effort grows with the code and not with the ways through it. The
  arguments of a call stay together. Where methods call each other in a
  circle, what comes around it is `{}`: `f(n + "x")` in `f` gives `{}x`,
  not `x`, `xx` and so on. More than 1000 texts at one place are `{}` too,
  and of one call at most 2500 places further up are looked at. Of a text
  with many alternatives, each is in one of the results, but not every
  combination. Nothing is executed.
  """

  alias SdmapJavaArchive.{Addresses, ClassFile, TextFlow}
  alias SdmapJavaFlow.{CallPlaces, Choices, Classes}
  alias SdmapReach.EveryWay
  alias SdmapSdk.{ControlFlow, Element, Link, Parallel}

  @loaded for persistence <- ["jakarta.persistence.", "javax.persistence."],
              type <- ~w(Embeddable Entity MappedSuperclass),
              do: persistence <> type

  @max_texts 1_000
  @max_places 2_500
  @max_combined 64
  @max_bodies 4

  @typedoc """
  The place of a call in the method that decides what it takes, `:unsure` if
  the method may end normally without it.
  """
  @type place ::
          Link.place() | {pos_integer() | nil, non_neg_integer() | nil, :unsure}

  @typedoc """
  What a call of a library gives: an object that stands for the first argument
  (`:first`), such as a statement for its text, the object that it is called on
  (`:same`), what the lambda gives that it is passed (`:called`), the call itself
  with that object (`:of`, for `made_calls/2`), or `nil` if that is not known.
  """
  @type gives :: (Addresses.member() -> :first | :same | :called | :of | nil)

  @typedoc """
  The setting that the configuration of the application has for a field or property,
  for a parameter of a method, or for what a call of a library with some texts asks it
  for: an expression such as `${app.dir}`, or nil.
  """
  @type configured ::
          (Addresses.member()
           | {Element.t(), non_neg_integer()}
           | {:asked, Addresses.member(), [Addresses.value()]} ->
             String.t() | nil)

  @typedoc """
  What `trace/3` reads: the classes and their methods, the elements by id,
  the ids of the methods that call each method, a reader of class files,
  what the configuration says, what a framework puts into fields, and the texts
  that a setting stands for (`settled/2`).
  """
  @type context :: %{
          java: Classes.t(),
          by_id: %{String.t() => Element.t()},
          callers: %{String.t() => [String.t()]},
          read: (Element.t() -> {:ok, binary()} | term()),
          configured: configured(),
          settled: (String.t() -> [String.t()]) | nil,
          in_fields: Classes.in_fields(),
          gives: gives(),
          cache: reference(),
          shared: :ets.table() | nil
        }

  @doc """
  The context of `trace/3`. The code of a class is read once per context
  and process.
  """
  @spec context(
          Classes.t(),
          %{String.t() => Element.t()},
          %{String.t() => [String.t()]},
          (Element.t() -> {:ok, binary()} | term()),
          configured(),
          Classes.in_fields(),
          gives()
        ) :: context()
  def context(
        java,
        by_id,
        callers,
        read,
        configured \\ fn _ -> nil end,
        in_fields \\ %{},
        gives \\ fn _call -> nil end
      ) do
    %{
      java: java,
      by_id: by_id,
      callers: callers,
      read: read,
      configured: configured,
      settled: nil,
      in_fields: in_fields,
      gives: gives,
      cache: make_ref(),
      shared: nil
    }
  end

  @doc """
  The context in which settings stand for the texts that `texts` gives for an expression,
  one for each profile that has another one, or none if the configuration does not say.
  A text with a setting of several values is one of several.

      @Value("${app.table}") String table;                  // app.table=orders
      void clear() { jdbc.update("delete from " + table); } // delete from orders
  """
  @spec settled(context(), (String.t() -> [String.t()])) :: context()
  def settled(ctx, texts), do: %{ctx | settled: texts}

  @doc """
  What `fun` gives for the context whose processes read the code of each class
  only once between them. It holds only while `fun` runs.
  """
  @spec shared(context(), (context() -> result)) :: result when result: term()
  def shared(ctx, fun) do
    table = :ets.new(__MODULE__, [:public, read_concurrency: true])

    try do
      fun.(%{ctx | shared: table})
    after
      :ets.delete(table)
    end
  end

  @doc """
  The call sites that `method`, parsed as `m`, has in its `addresses`
  (`t:SdmapJavaArchive.Addresses.site/0`), with the values of their
  arguments and receivers as `trace/3` follows them.

  A method reference that is handed the elements of a collection is a call
  with each of them, with `lambda: true`:

      List.of("delete from a", "delete from b").forEach(jdbc::execute);

  One of an object that `context/7` knows is a call on that object:

      List.of(em.createQuery("delete from Order")).forEach(Query::executeUpdate);
  """
  @spec sites(context(), Element.t(), map()) :: [map()]
  def sites(ctx, method, %{addresses: sites} = m),
    do: called(ctx, method, sites) ++ referred(ctx, method, Map.get(m, :address_references, []))

  defp called(_ctx, _method, []), do: []

  defp called(ctx, method, sites) do
    calls =
      with %{calls: calls} <- flow(ctx, method),
           do: Map.new(calls, &{{&1.call, &1.occurrence}, &1})

    never = unreached(method)

    for site <- sites, not is_map_key(never, {site.call, site.occurrence}) do
      case calls && calls[{site.call, site.occurrence}] do
        nil ->
          site

        call ->
          arguments = Enum.zip_with(site.arguments, call.arguments, &(&1 && &2))
          %{site | arguments: arguments, receiver: site.receiver && call.receiver}
      end
    end
  end

  # A reference is in the flow where the code makes it, without the
  # argument, and again, with it, where a call hands it out. One without
  # arguments counts for its object.
  defp referred(ctx, method, references) do
    for {_, _, descriptor} = call <- references,
        %{lambdas: lambdas} <- [flow(ctx, method)],
        arity = length(Addresses.types(descriptor)),
        %{call: ^call, arguments: arguments, receiver: receiver} = made <- lambdas,
        length(arguments) == arity and (arity > 0 or receiver != nil),
        nones = Enum.map(arguments, fn _ -> nil end) do
      %{
        call: call,
        lambda: true,
        occurrence: made.reference,
        arguments: arguments,
        receiver: receiver,
        details: nones,
        elements: nones
      }
    end
  end

  @doc """
  The calls that a method makes, with their receivers and arguments as the method
  itself puts them together, for an analyzer that reads what a library builds from
  them (`gives`), such as a path from `root.get("customer").get("name")`.
  """
  @spec made_calls(context(), Element.t()) :: [map()]
  def made_calls(ctx, method) do
    for %{occurrence: _} = call <- ctx |> flow(method) |> running(unreached(method)), do: call
  end

  @doc """
  The texts that `value` of `method` stands for, sorted, without repeats:
  one for each way through the code. What is not found is `:unknown`.
  """
  @spec trace(context(), Element.t(), TextFlow.value()) :: [Addresses.value()]
  def trace(ctx, method, value) do
    texts(ctx, value, %{method: method, arguments: nil})
  end

  defp texts(ctx, value, at),
    do:
      ctx
      |> expand(value, at)
      |> Enum.map(&plain/1)
      |> Enum.flat_map(&settle(ctx, &1))
      |> Enum.uniq()
      |> Enum.sort()

  defp settle(%{settled: nil}, value), do: [value]

  # Settings of one text are looked up together: they have their values in one profile.
  defp settle(ctx, value) do
    settings = for part <- value, text = setting(ctx, part), do: text

    case settings != [] and ctx.settled.(Enum.join(settings, "\0")) do
      [_ | _] = found -> Enum.map(found, &with_settings(ctx, value, String.split(&1, "\0")))
      _ -> [value]
    end
  end

  defp setting(_ctx, {:setting, text}), do: text
  defp setting(ctx, {kind, member}) when kind in [:field, :property], do: configured(ctx, member)
  defp setting(_ctx, _part), do: nil

  defp with_settings(ctx, value, texts) do
    {value, _} =
      Enum.map_reduce(value, texts, fn part, texts ->
        if setting(ctx, part), do: {{:text, hd(texts)}, tl(texts)}, else: {part, texts}
      end)

    Addresses.join([], value)
  end

  @doc """
  What the texts say that calls take, each with the method that decides it and
  the place there. Each of `calls` has its kind, the method that makes it, the
  place there and the value that it takes. `read` gives what an analyzer makes
  of a text at a call of a kind, such as the table of a statement.

      List<String> read(String file) { return Files.readAllLines(Path.of(file)); }
      List<String> orders() { return read("orders.csv"); }

  `orders` decides the file here, so it belongs to its call of `read`.
  What a method says whatever its callers pass stays with it, and so does
  what no caller decides. A lambda stands for the code that it is part of.

      void close(boolean paid) { db.update(paid ? "update invoice …" : "update reminder …"); }

  One call takes one of its texts each time it runs. What only some of them
  say has the choice in its place (`t:SdmapSdk.Link.choice/0`). The elements
  of a collection are no choice: a loop takes them all.

      void go() { run("delete from orders"); }
      void run(String sql) { if (on) jdbc.update(sql); }

  `go` decides the statement, but may not run it: its place is `:unsure`. It
  does so for sure if each method on the way gets to a call on every way
  (`SdmapReach.EveryWay`), be it one of several (`if (on) jdbc.update(sql);
  else jdbc.execute(sql);`) whose kinds say the same of the text, and each
  method that a call may run does. Of a method without code (abstract, or of an
  interface), these are known only where the object is: `this`, one created
  there, or one that a framework puts into the field; else it may be a lambda or
  of a class that the map does not have. A lambda may not run. The place of one
  of `calls` itself is always sure. What only some texts of a call say that is not sure is
  `:possible` there, and no choice.
  """
  @spec placed(
          context(),
          [{kind, {Element.t(), Link.place(), TextFlow.value()}}],
          (kind, [Addresses.part()] -> [fact])
        ) :: [{kind, Element.t(), place(), fact}]
        when kind: term(), fact: term()
  def placed(ctx, calls, read) do
    kinds = Enum.group_by(calls, &elem(&1, 0), &elem(&1, 1))
    found = for {kind, calls} <- kinds, do: {kind, of_kind(ctx, calls, &read.(kind, &1))}
    sure = together(ctx, kinds, found)

    for {kind, {_facts, placed}} <- Enum.sort_by(found, &elem(&1, 0)),
        {place, at, fact} <- placed,
        do: {kind, place, Map.get(sure, {place.id, at, fact}, at), fact}
  end

  # The sure places of facts that no kind surely says there, but several do
  # together. Of a text, only what all these kinds say counts.
  defp together(ctx, kinds, found) do
    unsure =
      for {kind, {_facts, placed}} <- found,
          {place, {_, _, how} = at, fact} when how in [:unsure, :possible] <- placed,
          reduce: %{},
          do: (all -> Map.update(all, {place.id, at, fact}, [kind], &[kind | &1]))

    several = for {_, [_, _ | _] = kinds} <- unsure, kind <- kinds, into: MapSet.new(), do: kind

    facts =
      for {kind, {facts, _placed}} <- found, kind in several, reduce: %{} do
        all -> Map.merge(all, facts, fn _text, one, other -> Enum.filter(one, &(&1 in other)) end)
      end

    {_, placed} = of_kind(ctx, Enum.flat_map(several, &kinds[&1]), &Map.get(facts, &1, []))
    sure = for {place, at, fact} <- placed, into: %{}, do: {{place.id, call(at), fact}, at}

    for {{id, at, fact} = key, _} <- unsure,
        at = sure[{id, call(at), fact}],
        into: %{},
        do: {key, at}
  end

  defp call(at), do: {elem(at, 0), elem(at, 1)}

  @doc """
  The attributes of a link that `method` has at these `places`
  (`SdmapSdk.Link.join_places/2`), with `runs: possible` if it may do it at none
  of them (`SdmapReach.EveryWay.put_runs/3`), such as in a method reference
  that may not run (`SdmapJavaArchive.Conditional`).
  """
  @spec put_places(map(), [place()], Element.t()) :: map()
  def put_places(attributes, places, method) do
    possible = CallPlaces.conditional(method)
    found = for place <- places, do: place |> at() |> possible(elem(place, 1) in possible)
    attributes |> Link.join_places(found) |> EveryWay.put_runs(found, method)
  end

  defp possible(attributes, true), do: Map.put(attributes, "runs", "possible")
  defp possible(attributes, false), do: attributes

  defp at({line, node, :unsure}), do: possible(at({line, node}), true)
  defp at(place), do: Link.put_places(%{}, [place])

  defp of_kind(ctx, calls, read) do
    start =
      for {method, at, value} <- Enum.sort_by(calls, fn {m, at, value} -> {m.id, at, value} end) do
        for value <- alternatives(value),
            do: %{method: method, value: value, place: {method, at}, way: [method.id], site: nil}
      end

    places = Enum.reduce(start, %{}, &places(ctx, &1, &2, map_size(&2) + @max_places))
    texts = for {_, %{own: own}} <- places, text <- own, uniq: true, do: text
    facts = facts(texts, read)
    says = says(places, facts)

    below =
      for {key, %{above: above}} <- places, up <- above, reduce: %{} do
        below -> Map.update(below, up, [key], &[key | &1])
      end

    keys = Enum.map(start, fn call -> Enum.map(call, &key/1) end)
    choices = Choices.read(keys, places, facts)
    start = keys |> Enum.concat() |> MapSet.new()
    calls = MapSet.new(start, &places[&1].place)
    gets_to = gets_to(ctx, %{places: places, below: below, calls: calls})

    for {fact, ends} <- ends(places, says),
        ways = reached(ends, &Map.get(below, &1, [])),
        first = first(start, ways, below, &(fact in says[&1])),
        {{place, at} = found, keys} <- Enum.group_by(first, &places[&1].place) do
      {place, at, fact, runs?(ctx, found, Enum.map(keys, &gets_to[&1]))}
    end
    |> Enum.sort_by(fn {place, {line, node}, fact, _} -> {place.id, line || 0, fact, node} end)
    |> Enum.map(fn {place, at, fact, sure?} ->
      {place, at |> Choices.put(choices, place, fact) |> unless_sure(sure?), fact}
    end)
    |> then(&{facts, &1})
  end

  # From how many texts on they are read in processes, which copy what `read` holds.
  @many 128

  defp facts(texts, read) when length(texts) < @many, do: Map.new(texts, &{&1, read.(&1)})

  defp facts(texts, read),
    do: texts |> Parallel.map(read, fn text, read -> {text, read.(text)} end) |> Map.new()

  # A call that may do nothing does not do one of its choices each time.
  defp unless_sure(at, true), do: at
  defp unless_sure({line, node, _choice}, false), do: {line, node, :possible}
  defp unless_sure({line, node}, false), do: {line, node, :unsure}

  # The facts that the own texts of each place say.
  defp says(places, facts) do
    Map.new(places, fn {key, %{own: own}} ->
      {key, for(text <- own, fact <- facts[text], into: MapSet.new(), do: fact)}
    end)
  end

  # The places without one above that say each fact.
  defp ends(places, says) do
    for {key, %{above: []}} <- places, fact <- says[key], reduce: %{} do
      ends -> Map.update(ends, fact, [key], &[key | &1])
    end
  end

  # From the call up, on the ways to where a text ends, the first places
  # whose own texts say it. A place may have many callers, of which few pass
  # that text, so the ways are walked along `below`.
  defp first(start, ways, below, says?) do
    above =
      for key <- ways, down <- Map.get(below, key, []), reduce: %{} do
        above -> Map.update(above, down, [key], &[key | &1])
      end

    ways
    |> Enum.filter(&(&1 in start))
    |> reached(&if says?.(&1), do: [], else: Map.get(above, &1, []))
    |> Enum.filter(says?)
  end

  # For each place the nodes, by method, at which the methods that it calls
  # surely pass the text on or make the call, or `:itself` for that call.
  # Each place is asked once, those below it first; one that needs itself
  # is not sure.
  defp gets_to(ctx, graph) do
    Enum.reduce(graph.places, %{}, fn {key, _}, known ->
      gets_to(ctx, graph, key, known)
    end)
  end

  defp gets_to(_ctx, _graph, key, known) when is_map_key(known, key), do: known

  defp gets_to(ctx, graph, key, known) do
    place = graph.places[key].place

    if place in graph.calls do
      Map.put(known, key, :itself)
    else
      down = passes_to(graph, place, key)

      known =
        Enum.reduce(down, Map.put(known, key, []), &gets_to(ctx, graph, &1, &2))

      nodes =
        for {id, _, _, _} = key <- down,
            {%{id: ^id}, {_, node}} = at <- [graph.places[key].place],
            runs?(ctx, at, [known[key]]),
            do: {id, node}

      Map.put(known, key, nodes)
    end
  end

  # The places that the call at `place` passes the text on to. What a lambda
  # captures has the place of its call, too.
  defp passes_to(graph, place, key) do
    Enum.flat_map(Map.get(graph.below, key, []), fn down ->
      if graph.places[down].place == place, do: passes_to(graph, place, down), else: [down]
    end)
  end

  defp runs?(ctx, {method, {_, node}}, gets_to) do
    if :itself in gets_to do
      true
    else
      nodes = gets_to |> Enum.concat() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      targets = targets(ctx, method, node)

      targets != [] and
        Enum.all?(targets, &(is_map_key(nodes, &1.id) and passes?(ctx, &1, nodes[&1.id])))
    end
  end

  defp passes?(ctx, method, nodes) do
    nodes = Enum.sort(Enum.uniq(nodes))

    cached(ctx, {:passes, method.id, nodes}, fn ->
      EveryWay.passes?(method.attributes["control_flow"], nodes)
    end)
  end

  # The methods that the call at a node may run; none where the map may lack
  # one. A method without code that the call names may be one of a lambda or of
  # a class that the map does not have, unless it knows the object.
  defp targets(_ctx, _method, nil), do: []

  defp targets(ctx, method, node) do
    nodes =
      cached(ctx, {:nodes, method.id}, fn ->
        List.to_tuple(method.attributes["control_flow"]["nodes"])
      end)

    call = elem(nodes, node)
    [owner, signature] = String.split(call["method"], "#", parts: 2)
    class = call["receiver"] || owner

    objects =
      if call["dispatch"] == true,
        do: objects(ctx, class_name(method), Classes.called_on(call, nodes), class, signature),
        else: [class]

    cached(ctx, {:targets, objects, signature}, fn ->
      methods = Enum.map(objects, &Classes.runs(ctx.java, &1, signature, :all))
      if nil in methods, do: [], else: Enum.uniq(methods)
    end)
  end

  # The classes that the object of a dispatched call may have, none if the map
  # may lack one.
  defp objects(ctx, caller, :this, _class, _signature), do: concrete(ctx, caller)

  defp objects(ctx, caller, origin, class, signature) do
    case Classes.objects(ctx.java, caller, origin, signature, ctx.in_fields, :all) do
      {classes, true} -> classes
      {_classes, false} -> []
      nil -> if Classes.runs(ctx.java, class, signature, :all), do: concrete(ctx, class), else: []
    end
  end

  defp concrete(ctx, class) do
    all = cached(ctx, :concrete, fn -> Classes.concrete(ctx.java, :all) end)
    Map.get(all, class, [])
  end

  defp class_name(method), do: method.key |> String.split("#", parts: 2) |> hd()

  defp reached(keys, next), do: reached(keys, next, MapSet.new(keys))

  defp reached([], _next, seen), do: seen

  defp reached([key | rest], next, seen) do
    new = key |> next.() |> Enum.uniq() |> Enum.reject(&(&1 in seen))
    reached(new ++ rest, next, Enum.into(new, seen))
  end

  defp key(%{method: method, value: value, place: {place, at}}),
    do: {method.id, value, place.id, at}

  # The places that a value comes from: the call, and the calls further up
  # that pass what it is made of, with the texts that each gives without its
  # callers and the keys of the places above, also by the call that passes
  # them (`groups`). A place is there once, however many ways lead to it.
  defp places(_ctx, [], done, _max), do: done

  defp places(ctx, now, done, max) do
    {done, next} =
      for at <- now, key = key(at), reduce: {done, []} do
        {done, next} when is_map_key(done, key) ->
          {done, next}

        {done, next} ->
          above = if map_size(done) < max, do: above(ctx, at), else: []
          from = %{method: at.method, arguments: [], passed?: above != []}
          own = texts(ctx, at.value, from)

          found = %{
            place: at.place,
            own: own,
            made_at: Map.new(own, &{&1, made_at(elem(at.place, 0), &1)}),
            above: Enum.map(above, &key/1),
            groups:
              above
              |> Enum.chunk_by(&{hd(&1.way), &1.site})
              |> Enum.map(&Enum.map(&1, fn up -> key(up) end)),
            one?: match?([_, _ | _], own) and one?(ctx, at.value, from, own)
          }

          {Map.put(done, key, found), [above | next]}
      end

    places(ctx, next |> Enum.reverse() |> Enum.concat(), done, max)
  end

  defp above(ctx, at) do
    for true <- [takes?(at.value)],
        {caller, arguments, site} <- calls(ctx, at.method),
        passed = passed_on(at, caller, arguments),
        passed != nil,
        place = if(lambda?(at.method), do: at.place, else: {caller, place(ctx, caller, site)}),
        value <- alternatives(passed),
        do: %{method: caller, value: value, place: place, way: [caller.id | at.way], site: site}
  end

  # Whether a value has one of its texts each time, and not those of all
  # elements of a collection: these are fewer if only the first ones count.
  defp one?(ctx, value, at, own),
    do: texts(Map.put(ctx, :elements, :first), value, at) == own

  # What a caller passes. Around a circle of calls, a value that comes back
  # as it was says nothing new (`nil`), and one that changed ends there.
  defp passed_on(at, caller, arguments) do
    passed = substitute(at.value, arguments)

    cond do
      caller.id not in at.way -> passed
      passed == at.value -> nil
      true -> substitute(passed, [])
    end
  end

  # The values of the branches, so that one that no caller passes is told
  # apart from one that they do.
  defp alternatives(value) do
    Enum.reduce(value, [[]], fn part, done ->
      options = with {:one_of, values} <- part, do: Enum.flat_map(values, &alternatives/1)
      options = if is_list(options), do: options, else: [[part]]
      for {d, v} <- pairs(done, options), uniq: true, do: Addresses.join(d, v)
    end)
  end

  defp lambda?(method), do: String.contains?(method.key, "#lambda$")

  # Whether a value has a parameter of the method somewhere in it.
  defp takes?({:parameter, _}), do: true
  defp takes?(part) when is_tuple(part), do: part |> Tuple.to_list() |> takes?()
  defp takes?(parts) when is_list(parts), do: Enum.any?(parts, &takes?/1)
  defp takes?(_other), do: false

  # The value with what a call passes in place of the parameters.
  defp substitute(nil, _arguments), do: nil

  defp substitute(value, arguments) do
    value
    |> Enum.flat_map(fn
      {:parameter, i} ->
        Enum.at(arguments, i) || [:unknown]

      {kind, values} when kind in [:one_of, :list] ->
        [{kind, each(values, arguments)}]

      {kind, value} when kind in [:element, :called] ->
        [{kind, substitute(value, arguments)}]

      {:of, object, part} ->
        [{:of, substitute(object, arguments), hd(substitute([part], arguments))}]

      {kind, member, passed} ->
        [{kind, member, each(passed, arguments)}]

      {kind, member, passed, class} ->
        [{kind, member, each(passed, arguments), class}]

      part ->
        [part]
    end)
    |> then(&Addresses.join([], &1))
  end

  defp each(values, arguments), do: Enum.map(values, &substitute(&1, arguments))

  # A collection or a lambda is no text, nor is a class but by itself, or where
  # an object stands for it.
  defp plain([{:class, _}] = value), do: value
  defp plain([{:text, "\0" <> _}, {:class, _}] = value), do: value

  defp plain(value) do
    value
    |> Enum.map(
      &if(is_tuple(&1) and elem(&1, 0) in [:list, :lambda, :class, :new], do: :unknown, else: &1)
    )
    |> then(&Addresses.join([], &1))
  end

  # The values that a value of the method `at` stands for: texts, fields
  # and properties, collections and lambdas of such, and unknown parts.
  defp expand(ctx, value, at) do
    Enum.reduce(value, [[]], fn part, done ->
      for {d, v} <- pairs(done, options(ctx, part, at)), uniq: true, do: Addresses.join(d, v)
    end)
  end

  # Every combination, or, of too many, as many as it takes for each value
  # to be in one: a statement with ten optional conditions has a thousand
  # texts that say no more than two do.
  defp pairs(done, values) when length(done) * length(values) <= @max_combined,
    do: for(d <- done, v <- values, do: {d, v})

  defp pairs(done, values) do
    count = max(length(done), length(values))
    done |> Stream.cycle() |> Stream.zip(Stream.cycle(values)) |> Enum.take(count)
  end

  defp all(ctx, values, at), do: values |> Enum.flat_map(&expand(ctx, &1, at)) |> Enum.uniq()

  defp options(ctx, {:one_of, values}, at), do: all(ctx, values, at)

  defp options(ctx, {:parameter, i}, %{arguments: nil} = at), do: passed(ctx, i, at)
  defp options(_ctx, {:parameter, _} = open, %{arguments: :open}), do: [[open]]
  defp options(_ctx, {:parameter, i}, at), do: at.arguments |> Enum.at(i) |> found()

  # A method of an enum, run on one of its constants.
  defp options(
         ctx,
         {:field, {class, _, _} = member} = field,
         %{class: {:constant, constant}} = at
       ) do
    if member not in at.others and class in [elem(constant, 0), created_as(ctx, constant)],
      do: stored_in(ctx, constant, member),
      else: options(ctx, field, Map.delete(at, :class))
  end

  defp options(ctx, {:field, {class, _, _} = member} = field, at) do
    class = if member in Map.get(at, :others, []), do: class, else: at[:class] || class
    fixed? = created(ctx, member) != nil or configured?(ctx, member) or loaded?(ctx, member)
    stored = if fixed?, do: [], else: stored(ctx, member, class) ++ in_field(ctx, member)
    if stored == [], do: [[field]], else: stored
  end

  defp options(ctx, {:result, {class, _, _} = member, arguments}, at),
    do: options(ctx, {:result, member, arguments, class}, at)

  defp options(ctx, {:result, member, arguments, class}, at),
    do: asked(ctx, member, Enum.map(arguments, &given(ctx, &1, at)), class)

  defp options(ctx, {:of, object, part}, at) do
    # Which constant it is, the callers say.
    if at[:passed?] == true and takes?(object) do
      [[:unknown]]
    else
      found = for value <- expand(ctx, object, at), found <- of(ctx, value, part, at), do: found
      found = Enum.uniq(found)
      if element?(object), do: counted(found, ctx), else: found
    end
  end

  defp options(ctx, {:list, values}, at), do: [[{:list, all(ctx, values, at)}]]

  defp options(ctx, {:lambda, member, arguments}, at),
    do: [[{:lambda, member, Enum.map(arguments, &(&1 && [{:one_of, given(ctx, &1, at)}]))}]]

  defp options(ctx, {:element, collection}, at) do
    elements =
      for value <- expand(ctx, collection, at),
          element <- element(value),
          uniq: true,
          do: element

    # What the code adds to a field in several places is in one collection.
    elements |> counted(ctx) |> found()
  end

  defp options(ctx, {:called, supplier}, at) do
    values =
      for value <- expand(ctx, supplier, at),
          given <- supplied(ctx, value, at),
          uniq: true,
          do: given

    found(values)
  end

  defp options(_ctx, part, _at), do: [[part]]

  # What a constant of an enum has, or, of an object that the code does not
  # name, what they all have. That of a parameter stays open with it.
  defp of(ctx, value, part, at) do
    case {constants(ctx, value), part} do
      {[], part} ->
        if takes?(value), do: [[{:of, value, part}]], else: options(ctx, part, at)

      {constants, {:field, member}} ->
        Enum.flat_map(constants, &stored_in(ctx, &1, member))

      {constants, {:result, member, arguments}} ->
        arguments = Enum.map(arguments, &given(ctx, &1, at))
        Enum.flat_map(constants, &result(ctx, member, arguments, {:constant, &1}))
    end
  end

  # An element of what a caller of the method passes stays open with it.
  defp element([{:list, values}]), do: values
  defp element(value), do: if(takes?(value), do: [[{:element, value}]], else: [])

  defp element?([{:element, _}]), do: true
  defp element?(_value), do: false

  # What `one?/4` asks for.
  defp counted(elements, %{elements: :first}), do: Enum.take(elements, 1)
  defp counted(elements, _ctx), do: elements

  defp supplied(ctx, [{:lambda, {class, _, _} = member, arguments}], at),
    do: result(ctx, member, Enum.map(arguments, &given(ctx, &1, at)), class)

  defp supplied(_ctx, value, _at), do: if(takes?(value), do: [[{:called, value}]], else: [])

  # The values of an argument, `nil` for a primitive one.
  defp given(ctx, argument, at), do: argument && expand(ctx, argument, at)

  defp found(values) when values in [nil, []], do: [[:unknown]]
  defp found(values), do: values

  # What the application asks its configuration for, or a result.
  defp asked(ctx, {class, _, _} = member, arguments, on) do
    texts = for [value] <- arguments, do: value

    case is_map_key(ctx.java.types, class) or length(texts) != length(arguments) or
           ctx.configured.({:asked, member, texts}) do
      text when is_binary(text) -> [[{:setting, text}]]
      _ -> result(ctx, member, arguments, on)
    end
  end

  ## Results

  # What a method returns on an object of `on`, with the values given for
  # its arguments.
  defp result(ctx, member, arguments, on) do
    returned = entry(ctx, {:result, member, on}, fn -> returned(ctx, member, on) end)
    ctx |> all(returned, %{method: nil, arguments: arguments}) |> found()
  end

  # What a method returns, with its parameters left open. One that only
  # reads a field stays a property, which the configuration may name.
  defp returned(ctx, {class, name, descriptor} = member, on) do
    values =
      for %Element{} = method <- [declared(ctx, on_constant(ctx, member, on))],
          bodies = bodies(ctx, method, on),
          length(bodies) <= @max_bodies,
          body <- bodies,
          %{returns: returns, others: others} <- [flow(ctx, body)],
          at = %{method: body, arguments: :open, class: on, others: others},
          value <- all(ctx, returns, at),
          not match?([{:class, _}], value),
          uniq: true,
          do: value

    if String.starts_with?(descriptor, "()") and
         Enum.all?(values, &(match?([{:field, _}], &1) or &1 == [:unknown])),
       do: [[property(class, name, descriptor)]],
       else: values
  end

  defp bodies(_ctx, method, {:constant, _}), do: [method]
  defp bodies(ctx, method, _on), do: Classes.bodies(ctx.java, method)

  defp property(class, name, descriptor),
    do: {:property, {class, Addresses.property_name(name), descriptor}}

  # A constant may have a class of its own: `PAID { String sql() { … } }`.
  defp on_constant(ctx, {_, name, descriptor}, {:constant, constant}),
    do: {created_as(ctx, constant), name, descriptor}

  defp on_constant(_ctx, member, _on), do: member

  # The method that a call names, declared in its class or further up.
  defp declared(ctx, {class, name, descriptor}) do
    with %Element{} = type <- ctx.java.types[class] do
      Enum.find_value(Classes.hierarchy(ctx.java, type), fn t ->
        Enum.find(Classes.methods(ctx.java, t), &(Classes.signature(&1) == name <> descriptor))
      end)
    end
  end

  ## Fields

  # What the methods of its class store in a field of an object of `class`,
  # as far as they say it.
  defp stored(ctx, member, class) do
    writes = cached(ctx, {:writes, member}, fn -> writes(ctx, member) end)

    classes = if ctx.java.types[class], do: [nil | kin(ctx, class)], else: Map.keys(writes)

    values =
      for on <- classes,
          is_map_key(writes, on),
          value <- entry(ctx, {:stored, member, on}, fn -> written(ctx, writes[on]) end),
          value != [:unknown],
          uniq: true,
          do: value

    if length(values) > @max_texts or match?([_, _ | _], Enum.uniq(makers(values))),
      do: [],
      else: Enum.sort(values)
  end

  # The methods that make the statements in these values (`mark/3`).
  defp makers({:text, "\0" <> marked}), do: [marked |> String.split("\0") |> Enum.at(3)]
  defp makers(part) when is_tuple(part), do: part |> Tuple.to_list() |> makers()
  defp makers(parts) when is_list(parts), do: Enum.flat_map(parts, &makers/1)
  defp makers(_other), do: []

  defp written(ctx, writes) do
    for {method, value} <- writes,
        found <- expand(ctx, value, %{method: method, arguments: nil}),
        Enum.any?(found, &says?(ctx, &1)),
        uniq: true,
        do: found
  end

  ## Constants of enums

  # The constants of an enum that a value names: itself, or those that the
  # code stores in a final field.
  defp constants(ctx, [{:field, {class, _, _} = member}]) do
    cond do
      created(ctx, member) != nil -> [member]
      ctx.java.types[class] == nil or configured?(ctx, member) -> []
      true -> cached(ctx, {:constants, member}, fn -> held(ctx, member) end)
    end
  end

  defp constants(_ctx, _value), do: []

  defp held(ctx, {class, name, _} = member) do
    type = ctx.java.types[class]
    field = Enum.find(type.attributes["fields"] || [], &(&1["name"] == name))

    values =
      for true <- ["final" in (field["access"] || [])],
          method <- Classes.methods(ctx.java, type),
          %{writes: writes} <- [flow(ctx, method)],
          {^member, value} <- writes,
          uniq: true,
          do: value

    named = for [{:field, field}] <- values, created(ctx, field) != nil, do: field
    if length(named) == length(values), do: named, else: []
  end

  defp created_as(ctx, constant), do: ctx |> created(constant) |> elem(0) |> elem(0)

  # Whether a database may fill the field too: it is one of an entity.
  defp loaded?(ctx, {class, _, _}) do
    cached(ctx, {:loaded, class}, fn ->
      type = ctx.java.types[class]
      type != nil and Enum.any?(Classes.annotations(type), &(&1["type"] in @loaded))
    end)
  end

  # The constructor of a constant, with what it is given.
  defp created(ctx, {class, _, _} = member) do
    if enum?(ctx, class),
      do: Map.get(cached(ctx, {:created, class}, fn -> creations(ctx, class) end), member)
  end

  defp creations(ctx, class) do
    for method <- Classes.methods(ctx.java, ctx.java.types[class]),
        Classes.method_name(method) == "<clinit>",
        %{writes: writes} <- [flow(ctx, method)],
        {member, [{:new, constructor, arguments}]} <- writes,
        into: %{},
        do: {member, {constructor, arguments}}
  end

  # What a field of a constant holds, by its constructor; if other code
  # stores something there too, what those of all do.
  defp stored_in(ctx, constant, {class, _, _} = member) do
    entry(ctx, {:stored_in, constant, member}, fn ->
      {constructor, arguments} = created(ctx, constant)

      values =
        if constructed?(ctx, member),
          do:
            ctx
            |> given_to(constructor, arguments, member, [])
            |> Enum.flat_map(&expand(ctx, &1, %{method: nil, arguments: []})),
          else: []

      if values == [],
        do: options(ctx, {:field, member}, %{method: nil, arguments: [], class: class}),
        else: values
    end)
  end

  # Whether only constructors write the field.
  defp constructed?(ctx, {class, _, _} = member) do
    cached(ctx, {:constructed, member}, fn ->
      Enum.all?(Classes.methods(ctx.java, ctx.java.types[class]), fn method ->
        flow = flow(ctx, method)

        Classes.method_name(method) == "<init>" or flow == nil or
          not Enum.any?(flow.writes, &match?({^member, _}, &1))
      end)
    end)
  end

  # What a constructor stores in the field, or the one that it calls.
  defp given_to(ctx, {class, "<init>", descriptor} = constructor, arguments, member, seen) do
    with false <- constructor in seen,
         %Element{} = method <- Classes.method(ctx.java, "#{class}#<init>#{descriptor}"),
         %{} = flow <- flow(ctx, method) do
      own = for {^member, value} <- flow.writes, do: substitute(value, arguments)
      if own == [], do: given_on(ctx, constructor, flow, arguments, member, seen), else: own
    else
      _ -> []
    end
  end

  defp given_on(ctx, constructor, flow, arguments, member, seen) do
    for %{call: {_, "<init>", _} = next, on: :this} = call <- flow.calls,
        passed = each(call.arguments, arguments),
        value <- given_to(ctx, next, passed, member, [constructor | seen]),
        do: value
  end

  # Whether an object of the class may be a constant of an enum: the enums,
  # the classes of their constants, and what they extend and implement.
  defp enum?(ctx, class) do
    enums =
      cached(ctx, :enums, fn ->
        for {_, type} <- ctx.java.types,
            chain = Classes.hierarchy(ctx.java, type),
            Enum.any?(chain, &(&1.attributes["super"] == "java.lang.Enum")),
            t <- chain,
            into: MapSet.new(),
            do: t.key
      end)

    class in enums
  end

  # The values that are stored in a field, with the method that has them, by
  # the class of the object as the code there has it (`nil` if it does not
  # tell, or the map does not know the class). For what a setter stores,
  # that is the class it is called on.
  defp writes(ctx, {class, name, _descriptor}) do
    writes =
      for %Element{} = type <- [ctx.java.types[class]],
          t <- Classes.hierarchy(ctx.java, type),
          method <- Classes.methods(ctx.java, t),
          %{writes: writes} <- [flow(ctx, method)],
          {{on, ^name, _}, value} <- writes,
          write <- set(ctx, method, value, on),
          uniq: true,
          do: write

    Enum.group_by(writes, fn {on, _} -> if ctx.java.types[on], do: on end, &elem(&1, 1))
  end

  defp set(ctx, method, [{:parameter, index}] = value, on) do
    by_framework = if arriving(ctx, method, index) == [], do: [], else: [{on, {method, value}}]

    by_framework ++
      for {caller, arguments, site} <- calls(ctx, method),
          value = Enum.at(arguments, index),
          do: {called_on(caller, site), {caller, value}}
  end

  defp set(_ctx, method, value, on),
    do: [{if(takes?(value), do: nil, else: on), {method, value}}]

  # The class of the object that a call is made on. Of a static method and
  # of a lambda it says nothing.
  defp called_on(caller, %{on: :this}), do: caller.key |> String.split("#") |> hd()
  defp called_on(_caller, %{on: class}) when is_binary(class), do: class
  defp called_on(_caller, %{call: {class, "<init>", _}, on: nil}), do: class
  defp called_on(_caller, %{call: {class, _, _}, receiver: [_ | _]}), do: class
  defp called_on(_caller, _site), do: nil

  # The classes that a class shares objects with: those below it, with all
  # that they extend and implement.
  defp kin(ctx, class) do
    cached(ctx, {:kin, class}, fn ->
      below = cached(ctx, :below, fn -> below(ctx.java) end)
      kin = for type <- below[class], t <- Classes.hierarchy(ctx.java, type), do: t.key
      Enum.sort(Enum.uniq(kin))
    end)
  end

  defp below(java) do
    pairs = for {_, type} <- java.types, t <- Classes.hierarchy(java, type), do: {t.key, type}
    Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))
  end

  # Whether a part says something: not what the code or the configuration
  # does not tell. A class that a field holds or a method returns often
  # differs by subclass (`super(Order.class)`), so it says nothing.
  defp says?(_ctx, :unknown), do: false
  defp says?(_ctx, {:class, _}), do: false
  defp says?(_ctx, {:new, _, _}), do: false
  defp says?(ctx, {kind, member}) when kind in [:field, :property], do: configured?(ctx, member)
  defp says?(_ctx, _part), do: true

  ## Callers

  defp passed(ctx, index, %{method: method}) do
    entry(ctx, {:passed, method.id, index}, fn ->
      by_callers =
        for {caller, value} <- by_callers(ctx, method, index),
            found <- expand(ctx, value, %{method: caller, arguments: nil}),
            uniq: true,
            do: found

      arriving(ctx, method, index) ++ by_callers
    end)
  end

  # What a framework passes for a parameter: a setting, or beans.
  defp arriving(ctx, method, index) do
    beans =
      for %{"parameter" => ^index} = i <- method.attributes["injected"] || [], do: i["beans"]

    case ctx.configured.({method, index}) do
      nil -> returned_by(ctx, Enum.concat(beans))
      text -> [[{:setting, text}]]
    end
  end

  defp in_field(ctx, {class, name, _descriptor}) do
    with %Element{attributes: %{"fields" => fields}} <- ctx.java.types[class],
         %{"injected" => beans} <- Enum.find(fields, &(&1["name"] == name)) do
      returned_by(ctx, beans)
    else
      _ -> []
    end
  end

  # What the methods return that make these beans. A bean may be an object of a class.
  defp returned_by(ctx, beans) do
    for key <- beans,
        [class, signature] <- [String.split(key, "#", parts: 2)],
        [name, args] = String.split(signature, "(", parts: 2),
        value <- result(ctx, {class, name, "(" <> args}, [], class),
        value != [:unknown],
        uniq: true,
        do: value
  end

  # What each caller passes as that parameter.
  defp by_callers(ctx, method, index) do
    passed =
      for {caller, arguments, _site} <- calls(ctx, method),
          value = Enum.at(arguments, index),
          do: {caller, value}

    Enum.uniq_by(passed, fn {caller, value} -> {caller.id, value} end)
  end

  # The arguments of each call of the method, or of one further up that it
  # overrides, by the methods that the map has as their callers.
  defp calls(ctx, method),
    do: cached(ctx, {:calls, method.id}, fn -> find_calls(ctx, method) end)

  defp find_calls(ctx, method) do
    methods = [method | Classes.overridden(ctx.java, method)]
    signature = Classes.signature(method)

    ids =
      for m <- methods,
          id <- Map.get(ctx.callers, m.id, []),
          into: MapSet.new([method.id]),
          do: id

    for id <- Enum.sort(ids),
        %Element{type: "function"} = caller <- [ctx.by_id[id]],
        site <- Map.get(sites_of(ctx, caller), signature, []),
        Enum.any?(methods, &names?(ctx, site.call, &1)),
        do: {caller, site.arguments, site}
  end

  # The calls and lambdas of a method by what they name.
  defp sites_of(ctx, method) do
    cached(ctx, {:sites, method.id}, fn ->
      ctx
      |> flow(method)
      |> running(unreached(method))
      |> Enum.group_by(fn %{call: {_, name, descriptor}} -> name <> descriptor end)
    end)
  end

  defp running(nil, _never), do: []

  defp running(%{calls: calls, lambdas: lambdas}, never),
    do: Enum.reject(calls, &is_map_key(never, {&1.call, &1.occurrence})) ++ lambdas

  # The calls of a method that never run, as the bytecode names and counts
  # them.
  defp unreached(method) do
    never = ControlFlow.never(method.attributes["control_flow"])

    if Enum.empty?(never) do
      %{}
    else
      for {{call, false}, nodes} <- CallPlaces.read(method),
          {{i, _node}, n} <- nodes |> Tuple.to_list() |> Enum.with_index(),
          i in never,
          into: %{},
          do: {{call, n}, true}
    end
  end

  # The place of a call, or of a lambda (no `occurrence`).
  defp place(ctx, method, site) do
    places = cached(ctx, {:places, method.id}, fn -> CallPlaces.read(method) end)
    CallPlaces.place(places, site)
  end

  # Whether a call names the method: in its class, or in one below that
  # inherits it.
  defp names?(ctx, {class, name, descriptor}, method) do
    [owner, signature] = String.split(method.key, "#", parts: 2)

    signature == name <> descriptor and
      (class == owner or
         (name != "<init>" and ctx.java.types[class] != nil and
            Enum.any?(Classes.hierarchy(ctx.java, ctx.java.types[class]), &(&1.key == owner))))
  end

  ## The table

  # The values of a parameter, a field or a result. Each is found once.
  # Entries that need each other form a circle: it is found first (by
  # Tarjan's algorithm), and then each is what it says with the others
  # unknown, whichever was asked for first.
  defp entry(ctx, key, find) do
    key = {ctx[:elements], key}
    table = {__MODULE__, ctx.cache, :entry}
    open = Process.get(table, %{depth: 0, low: nil, circle: []})

    case Process.get({table, key}) do
      {:found, values} ->
        values

      {:open, depth} ->
        Process.put(table, %{open | low: min(open.low, depth)})
        [[:unknown]]

      nil ->
        Process.put({table, key}, {:open, open.depth})
        circle = [{key, find} | open.circle]
        Process.put(table, %{depth: open.depth + 1, low: nil, circle: circle})
        values = values(find)
        now = Process.get(table)

        if now.low < open.depth do
          Process.put(table, %{now | depth: open.depth, low: min(open.low, now.low)})
          values
        else
          close(table, key, values, now)
          Process.put(table, open)
          {:found, values} = Process.get({table, key})
          values
        end
    end
  end

  defp close(table, key, values, %{low: nil}), do: Process.put({table, key}, {:found, values})

  defp close(table, key, _values, %{circle: circle}) do
    {above, [last | _]} = Enum.split_while(circle, &(elem(&1, 0) != key))
    circle = [last | above]
    Process.delete(table)
    for {key, _} <- circle, do: Process.put({table, key}, {:found, [[:unknown]]})
    found = for {key, find} <- circle, do: {key, values(find)}
    for {key, values} <- found, do: Process.put({table, key}, {:found, values})
  end

  defp values(find) do
    values = find.() |> Enum.uniq() |> Enum.sort()
    if values == [] or length(values) > @max_texts, do: [[:unknown]], else: values
  end

  ## Code

  # What a method does with texts (`t:SdmapJavaArchive.TextFlow.t/0`), or
  # nil if its code is not known.
  defp flow(ctx, method) do
    with %Element{} = class <- class(ctx, method) do
      Map.get(flows(ctx, class), Classes.signature(method))
    end
  end

  defp class(ctx, method),
    do: ctx.by_id[method.parent] || ctx.java.types[hd(String.split(method.key, "#"))]

  @doc "The text before the one that an object stands for, which tells its maker."
  @spec mark(Addresses.member(), String.t(), non_neg_integer()) :: String.t()
  def mark({class, name, descriptor}, method, n),
    do: Enum.map_join([class, name, descriptor, method, n], &"\0#{&1}") <> "\0"

  @doc """
  The `call` that made the object that a value stands for, with its `occurrence`
  in the `method` with a key, and its text; `nil` if it is no object.
  """
  @spec made(TextFlow.value()) :: {map(), TextFlow.value()} | nil
  def made([{:text, "\0" <> marked} | rest]) do
    with [class, name, descriptor, method, n, text] <- String.split(marked, "\0", parts: 6),
         {n, ""} <- Integer.parse(n) do
      text = if text == "", do: rest, else: [{:text, text} | rest]
      {%{call: {class, name, descriptor}, occurrence: n, method: method}, text}
    else
      _ -> nil
    end
  end

  def made(_value), do: nil

  @doc """
  Of the calls `created` that make an object (`made/1`), those whose object other
  code gets (`SdmapJavaFlow.Reaching.leaving/2`) and none of the calls `executed`
  takes. `trace` gives the values of a call, as `trace/3`. An object that another
  one is made of, such as the `CriteriaUpdate` of a query, is taken by that one.
  """
  @spec unexecuted([{call, leaves? :: boolean()}], [call], (call -> [TextFlow.value()])) :: [call]
        when call: term()
  def unexecuted(created, executed, trace) do
    inner = for {call, _} <- created, {_, text} <- Enum.map(trace.(call), &made/1), do: text
    taken = for call <- executed, text <- trace.(call), into: MapSet.new(inner), do: text
    for {call, true} <- created, not Enum.any?(trace.(call), &(&1 in taken)), do: call
  end

  # The node of the call in a method that made what a text is of.
  defp made_at(%Element{key: key} = method, text) do
    case made(text) do
      {%{method: ^key} = maker, _} ->
        method |> CallPlaces.read() |> CallPlaces.place(maker) |> elem(1)

      _ ->
        nil
    end
  end

  defp flows(ctx, class) do
    cached(ctx, {:flows, class.id}, fn ->
      between(ctx.shared, class.id, fn -> read_flows(ctx, class) end)
    end)
  end

  # The first process that asks for `key` works it out, the others wait for it. If
  # that fails, the next one tries.
  defp between(nil, _key, find), do: find.()

  defp between(table, key, find) do
    case :ets.lookup(table, key) do
      [{_, {:found, value}}] ->
        value

      _ ->
        if :ets.insert_new(table, {key, :open}) do
          try do
            value = find.()
            :ets.insert(table, {key, {:found, value}})
            value
          after
            :ets.delete_object(table, {key, :open})
          end
        else
          Process.sleep(1)
          between(table, key, find)
        end
    end
  end

  defp read_flows(ctx, class) do
    gives = fn call, {method, n} ->
      with :first <- ctx.gives.(call), do: {:first, mark(call, class.key <> "#" <> method, n)}
    end

    with {:ok, bytes} <- ctx.read.(class),
         {:ok, parsed} <- ClassFile.parse(bytes, text_flow: {&enum?(ctx, &1), gives}) do
      for m <- parsed.methods, m.text_flow, into: %{}, do: {m.name <> m.descriptor, m.text_flow}
    else
      _ -> %{}
    end
  end

  defp configured?(ctx, member), do: configured(ctx, member) != nil

  defp configured(ctx, member),
    do: cached(ctx, {:configured, member}, fn -> ctx.configured.(member) end)

  @doc """
  What `find` gives for `key`, worked out once per context and process: for
  what many texts ask for, such as the setting that a field holds.
  """
  @spec once(context(), term(), (-> value)) :: value when value: term()
  def once(ctx, key, find), do: cached(ctx, {:once, key}, find)

  # What many values ask for again and again.
  defp cached(ctx, key, fun) do
    key = {__MODULE__, ctx.cache, key}

    case Process.get(key) do
      {:cached, value} ->
        value

      nil ->
        value = fun.()
        Process.put(key, {:cached, value})
        value
    end
  end
end
