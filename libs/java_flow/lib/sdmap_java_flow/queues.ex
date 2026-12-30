# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Queues do
  @moduledoc """
  The queues of `java.util.concurrent` over which one thread hands objects to
  another:

      waiting.put(order);                    // OrderController.place
      while (true) pack(waiting.take());     // Packer.run, in its own thread

  A queue is the object that `new` makes. From there it is followed through
  variables, fields, parameters, results and lambdas, across classes and
  `jar` sources, to the calls that put something in and take it out. A
  static field that no method in sight writes stands for a queue, too. It
  is named after the field that is nearest to where it is made, such as
  `shop.OrderController#waiting`, else after the method that makes it.

  Who takes an object is the method that works with it: of a method that only
  returns it (`return queue.take()`), what calls it. What follows is known
  from the node at which it has the object.

  Not found are

    * a queue that is no hand-over: one that a single method fills and
      empties, or a pool, which gets only back what was taken from it but for
      what constructors put in;
    * lambdas in a queue: who puts one in already calls its code;
    * collections that are not made for several threads, such as `ArrayDeque`.

  A place may see several queues, such as a class that sends on the one that
  its constructor gets. Then each of them is only possible there, and with
  more than eight it is `open` which. So each place is visited at most nine
  times, and the work grows with the places that hand a value on. Of several
  methods that take from a queue, each only possibly gets an object.

  In a `catch` block the map does not tell what a variable holds, so a queue
  is not found there.

  A client from which code fetches messages is an object of the same kind, and
  what works with a message is found in the same way (`clients/3`).
  """

  alias SdmapJavaArchive.Holders
  alias SdmapSdk.{ControlFlow, Element, Link}

  @queue %{
    package: "java.util.concurrent.",
    made: ~r/^java\.util\.concurrent\.\w*(Queue|Deque)$/,
    on: ~r/^java\.util\.concurrent\.\w*(Queue|Deque)#/,
    used: ~r/^java\.util\./
  }
  # The queues that a place may hold.
  @most 8
  # How many places on what is taken from a queue is looked for in it again.
  @near 1000

  @typedoc "Where a method (its id) uses a queue: at the `nodes` of its `control_flow`, surely or not."
  @type use :: %{method: String.t(), nodes: [non_neg_integer()], sure: boolean()}

  @typedoc "A queue, by its name `Class#field`: who puts objects in and who works with what is taken."
  @type queue :: %{name: String.t(), puts: [use()], takes: [use()]}

  @typedoc """
  A kind of client: how the names of its classes begin (`package`), what they
  match, those of the calls on it, and those of the calls that take messages from
  it.
  """
  @type client :: %{package: String.t(), made: Regex.t(), on: Regex.t(), takes: Regex.t()}

  @doc """
  The queues that `methods` use, by name, and as `open` where too many
  queues are possible; `links` say which methods implement which.
  """
  @spec find([Element.t()], [Link.t()]) :: %{queues: [queue()], open: [use()]}
  def find(methods, links) do
    ctx = context(methods, links, @queue)
    static = for {:field, _, _} = field <- ctx.on, ctx.static[field], do: field
    made = Enum.sort(ctx.made ++ Enum.reject(static, &is_map_key(ctx.written, &1)))
    {_seen, ctx} = follow(made, ctx, :infinity)
    queues(ctx, made)
  end

  @doc """
  The clients of a kind that `methods` use, such as a `KafkaConsumer`: who works
  with the messages that are taken from each (`takes`), and the other `calls` on
  it. A client that something else makes, such as a framework, is the field or
  the call that gives it.

      consumer.subscribe(List.of("orders"));                 // calls
      for (var record : consumer.poll(second)) pack(record); // takes
  """
  @spec clients([Element.t()], [Link.t()], client()) :: [%{takes: [use()], calls: [use()]}]
  def clients(methods, links, kind) do
    ctx = context(methods, links, Map.put(kind, :used, kind.on))
    {seen, ctx} = follow(ctx.made, ctx, :infinity)

    # A field may hold what a call gives, so those come first.
    {made, _seen, ctx} =
      Enum.reduce([:node, :field], {ctx.made, seen, ctx}, fn place, {made, seen, ctx} ->
        more = for on <- ctx.on, elem(on, 0) == place, not is_map_key(seen, on), do: on
        {seen, ctx} = follow(more, ctx, :infinity, seen)
        {more ++ made, seen, ctx}
      end)

    {seen, _nearest} = spread(Enum.sort(made), ctx)
    does = fn node, _at -> if node["method"] =~ kind.takes, do: :take, else: :call end

    for {_made, uses} <- ctx |> uses(seen, does) |> by_queue() do
      takes = for {:take, id, node, i, sure} <- uses, do: {id, node, i, sure}
      takers = Enum.flat_map(takes, &taker(&1, ctx))

      %{
        takes: join(for {id, i, sure, _last?} <- takers, do: use(id, [i], sure)),
        calls: for({:call, id, _node, i, sure} <- uses, do: use(id, [i], sure))
      }
    end
  end

  defp context(methods, links, kind) do
    code =
      for m <- methods,
          [_ | _] = nodes <- [nodes(m)],
          into: %{},
          do: {m.id, %{method: m, class: class(m.key), nodes: List.to_tuple(nodes)}}

    runs = runs(code, methods, links)
    keys = group(for {key, ids} <- runs, id <- ids, do: {id, key})
    ctx = %{code: code, runs: runs, keys: keys, next: %{}, read: %{}, kind: kind}
    Map.merge(ctx, places(ctx))
  end

  @doc "Whether one of the elements is a method that makes or uses such a queue."
  @spec any?([Element.t()]) :: boolean()
  def any?(elements) do
    # An attribute with patterns compiles them wherever it stands.
    queue = @queue

    Enum.any?(elements, fn e ->
      e |> nodes() |> Enum.any?(&(made?(&1, queue) or on?(&1, queue)))
    end)
  end

  defp nodes(%{type: "function"} = m), do: ControlFlow.nodes(m.attributes["control_flow"])
  defp nodes(_element), do: []

  defp made?(%{"kind" => "create", "class" => class}, kind) when is_binary(class),
    do: String.starts_with?(class, kind.package) and class =~ kind.made

  defp made?(_node, _kind), do: false

  defp on?(%{"kind" => "call", "method" => key}, kind) when is_binary(key),
    do: String.starts_with?(key, kind.package) and key =~ kind.on

  defp on?(_node, _kind), do: false

  # What each object is used for: `{objects, what, method, node, number}`. Only
  # the methods that one gets to are looked at.
  defp uses(ctx, seen, does) do
    for {id, true} <- ctx.read,
        at = ctx.code[id],
        {%{"kind" => "call", "method" => key} = node, i} when is_binary(key) <- numbered(at),
        not is_map_key(node, "lambda") and is_map_key(node, "on"),
        key =~ ctx.kind.used,
        cell <- cells(node["on"], id, at),
        queues = seen[cell],
        queues != nil,
        does = does.(node, at),
        does != nil,
        uniq: true,
        do: {queues, does, id, node, i}
  end

  defp by_queue(uses) do
    for(
      {queues, does, id, node, i} <- uses,
      queues != :many,
      q <- queues,
      do: {q, {does, id, node, i, match?([_], queues)}}
    )
    |> group()
    |> Enum.sort()
  end

  defp queues(ctx, made) do
    {seen, nearest} = spread(made, ctx)
    uses = uses(ctx, seen, &does/2)

    {queues, _ctx} =
      uses
      |> by_queue()
      |> Enum.flat_map_reduce(ctx, fn {made, uses}, ctx ->
        queue(nearest[made], Enum.sort(uses), ctx)
      end)

    %{
      queues: queues |> Enum.group_by(& &1.name) |> Enum.sort() |> Enum.map(&joined/1),
      open: for({:many, _does, id, _node, i} <- uses, do: use(id, [i], false)) |> Enum.sort()
    }
  end

  defp numbered(%{nodes: nodes}), do: nodes |> Tuple.to_list() |> Enum.with_index()

  # One look at all the code: where queues are made, the calls of each key, and
  # the methods that read each field.
  defp places(ctx) do
    all =
      for {id, at} <- ctx.code,
          {node, i} <- numbered(at),
          place <- place(node, id, i, ctx) ++ reads(node, id, at),
          do: place

    %{
      made: for({:made, place} <- all, do: place),
      on: Enum.uniq(for {:on, place, _static?} <- all, do: place),
      static: for({:on, field, true} <- all, into: %{}, do: {field, true}),
      written: for({:write, field} <- all, into: %{}, do: {field, true}),
      calls: group(for {:call, call} <- all, do: call),
      readers: group(for {:read, read} <- all, do: read)
    }
  end

  defp place(%{"kind" => "write", "class" => class, "field" => name}, _id, _i, _ctx),
    do: [{:write, {:field, class, name}}]

  defp place(%{"method" => key}, id, i, ctx) when is_map_key(ctx.runs, key),
    do: [{:call, {key, {id, i}}}]

  defp place(node, id, i, ctx) do
    cond do
      made?(node, ctx.kind) -> [{:made, {:node, id, i}}]
      on?(node, ctx.kind) -> on(node["on"], id, ctx.code[id])
      true -> []
    end
  end

  defp on(value, id, at),
    do: for(place <- cells(value, id, at), do: {:on, place, match?(%{"static" => _}, value)})

  defp reads(node, id, at) do
    for value <- [node["on"], node["value"] | List.wrap(node["from"])],
        is_map(value),
        {:field, _, _} = field <- cells(value, id, at),
        do: {:read, {field, id}}
  end

  # The places that a value gets to from `places`, the nearest first, up to a
  # number of them, and `ctx` with the steps in the methods on the way (`next`).
  defp follow(places, ctx, most, seen \\ %{})
  defp follow([], ctx, _most, seen), do: {seen, ctx}
  defp follow(_places, ctx, most, seen) when map_size(seen) >= most, do: {seen, ctx}

  defp follow(places, ctx, most, seen) do
    ctx = places |> Enum.flat_map(&methods(&1, ctx)) |> Enum.reduce(ctx, &read/2)
    seen = Map.merge(seen, Map.new(places, &{&1, true}))
    new = places |> Enum.flat_map(&next(&1, ctx)) |> Enum.uniq()
    new |> Enum.reject(&is_map_key(seen, &1)) |> follow(ctx, most, seen)
  end

  # The methods with code that may hand on what is at a place.
  defp methods({kind, id, _}, _ctx) when kind in [:node, :parameter], do: [id]
  defp methods({:out, key}, ctx), do: for({id, _i} <- Map.get(ctx.calls, key, []), do: id)
  defp methods({:field, _, _} = field, ctx), do: Map.get(ctx.readers, field, [])
  defp methods(_place, _ctx), do: []

  defp read(id, ctx) when is_map_key(ctx.read, id), do: ctx

  defp read(id, ctx) do
    at = ctx.code[id]
    steps = for {node, i} <- numbered(at), step <- handed_on({id, at, node, i}, ctx), do: step

    next =
      Enum.reduce(steps, ctx.next, fn {from, to}, next ->
        Map.update(next, from, [to], &[to | &1])
      end)

    %{ctx | next: next, read: Map.put(ctx.read, id, true)}
  end

  # The next places from one: a method that a call runs gets its parameters, and
  # its result is that of the call.
  defp next({:result, id}, ctx), do: for(key <- Map.get(ctx.keys, id, []), do: {:out, key})
  defp next({:into, key, p}, ctx), do: for(id <- ctx.runs[key], do: {:parameter, id, p})
  defp next(place, ctx), do: Map.get(ctx.next, place, [])

  # ---- The places of a value ----

  # A place is a node, a parameter or the result of a method, or a field. All
  # calls of one key share its `:into` (a parameter) and `:out` (the result),
  # so that calls and the methods that they may run are not paired.
  defp cells(%{"one_of" => values}, id, at), do: Enum.flat_map(values, &cells(&1, id, at))
  defp cells(%{"parameter" => p}, id, _at), do: [{:parameter, id, p}]
  defp cells(%{"field" => name} = v, _id, at), do: [{:field, v["in"] || at.class, name}]

  defp cells(%{"static" => key}, _id, _at) do
    case String.split(key, "#") do
      [class, name] -> [{:field, class, name}]
      _ -> []
    end
  end

  defp cells(%{"node" => i}, id, at) do
    case elem(at.nodes, i) do
      %{"kind" => "read", "class" => class, "field" => name} -> [{:field, class, name}]
      _ -> [{:node, id, i}]
    end
  end

  defp cells(_value, _id, _at), do: []

  # From which place a node hands a value to which.
  defp handed_on({id, at, %{"kind" => "write", "field" => name} = node, _i}, _ctx),
    do: for(from <- cells(node["value"], id, at), do: {from, {:field, node["class"], name}})

  defp handed_on({id, at, %{"kind" => "return"} = node, _i}, _ctx),
    do: for(from <- cells(node["value"], id, at), do: {from, {:result, id}})

  defp handed_on({id, at, %{"method" => "java.util.Objects#requireNonNull(" <> _} = node, i}, _),
    do:
      for(
        from <- node["from"] |> List.wrap() |> hd() |> cells(id, at),
        do: {from, {:node, id, i}}
      )

  defp handed_on({id, at, %{"method" => key} = node, i}, ctx) when is_map_key(ctx.runs, key) do
    given =
      for {value, p} <- node |> arguments(key, ctx) |> Enum.with_index(),
          from <- cells(value, id, at),
          do: {from, {:into, key, p}}

    if is_map_key(node, "lambda"), do: given, else: [{{:out, key}, {:node, id, i}} | given]
  end

  defp handed_on(_step, _ctx), do: []

  # The values of the parameters: a lambda captures `this` before them.
  defp arguments(node, key, ctx) do
    values = List.wrap(node["from"])
    static? = &("static" in Map.get(ctx.code[&1].method.attributes, "access", []))

    if is_map_key(node, "lambda") and not is_map_key(node, "on") and
         not Enum.any?(ctx.runs[key], static?),
       do: Enum.drop(values, 1),
       else: values
  end

  # The methods with code that a call of each key may run.
  defp runs(code, methods, links) do
    keys = Map.new(methods, &{&1.id, &1.key})

    below =
      for %{type: type, from: from, to: to} <- links,
          type in ["overrides", "implements"] and is_map_key(code, from) and is_map_key(keys, to),
          do: {keys[to], from}

    own = for {id, at} <- code, do: {at.method.key, id}
    Map.new(group(own ++ below), fn {key, ids} -> {key, Enum.uniq(ids)} end)
  end

  # ---- The queues ----

  # The queues that each place may hold, or `:many`, and the field nearest
  # to where each is made (or the place itself).
  defp spread(made, ctx) do
    Enum.reduce(made, {%{}, %{}}, fn queue, {seen, nearest} ->
      {places, seen} = level([queue], ctx, queue, {%{}, seen})
      fields = for {{:field, _, _} = field, depth} <- places, do: {depth, field}
      {_depth, name} = Enum.min(fields, fn -> {0, queue} end)
      {seen, Map.put(nearest, queue, name)}
    end)
  end

  defp level(places, ctx, queue, state, depth \\ 0)
  defp level([], _ctx, _queue, state, _depth), do: state

  defp level(places, ctx, queue, {here, seen}, depth) do
    {new, state} =
      Enum.flat_map_reduce(places, {here, seen}, fn place, {here, seen} ->
        cond do
          is_map_key(here, place) or seen[place] == :many ->
            {[], {here, seen}}

          length(Map.get(seen, place, [])) == @most ->
            {next(place, ctx), {here, Map.put(seen, place, :many)}}

          true ->
            {next(place, ctx),
             {Map.put(here, place, depth), Map.update(seen, place, [queue], &[queue | &1])}}
        end
      end)

    level(new, ctx, queue, state, depth + 1)
  end

  # Whether a call puts something in or takes it out.
  defp does(node, at) do
    key = node["method"]

    cond do
      Holders.taken?(key) -> :take
      Holders.added(key) in [nil, []] -> nil
      Enum.any?(List.wrap(node["from"]), &lambda?(&1, at)) -> nil
      true -> :put
    end
  end

  defp lambda?(%{"node" => i}, at), do: is_map_key(elem(at.nodes, i), "lambda")
  defp lambda?(_value, _at), do: false

  defp queue(at, uses, ctx) do
    puts = for {:put, id, node, i, sure} <- uses, do: {id, node, i, sure}
    takes = for {:take, id, node, i, sure} <- uses, do: {id, node, i, sure}

    with [_ | _] <- puts,
         [_ | _] <- takes,
         takers = Enum.flat_map(takes, &taker(&1, ctx)),
         false <- alone?(puts, takers),
         {false, ctx} <- pool(puts, takes, ctx) do
      # Each object goes to one of those that take.
      one? = match?([_], for({id, _i, _sure, true} <- takers, uniq: true, do: id))

      queue = %{
        name: name(at, ctx),
        puts: for({id, _node, i, sure} <- puts, do: use(id, [i], sure)),
        takes: for({id, i, sure, _last?} <- takers, do: use(id, [i], sure and one?))
      }

      {[queue], ctx}
    else
      {true, ctx} -> {[], ctx}
      _ -> {[], ctx}
    end
  end

  defp use(id, nodes, sure), do: %{method: id, nodes: nodes, sure: sure}

  defp name({:field, class, name}, _ctx), do: class <> "#" <> name

  defp name({:node, id, _i}, ctx),
    do: ctx.code[id].method.key |> String.split("(") |> hd()

  # The uses of the queues of one name, those of a method as one.
  defp joined({name, queues}) do
    %{
      name: name,
      puts: queues |> Enum.flat_map(& &1.puts) |> join(),
      takes: queues |> Enum.flat_map(& &1.takes) |> join()
    }
  end

  @doc "The uses of each method as one, by method."
  @spec join([use()]) :: [use()]
  def join(uses) do
    for {id, uses} <- uses |> Enum.group_by(& &1.method) |> Enum.sort() do
      nodes = uses |> Enum.flat_map(& &1.nodes) |> Enum.uniq() |> Enum.sort()
      use(id, nodes, Enum.any?(uses, & &1.sure))
    end
  end

  # Who works with what a call takes, and from which node on.
  defp taker({id, node, i, sure}, ctx) do
    at = ctx.code[id]
    # `drainTo` puts it into the collection that it gets.
    value = if name_of(node) == "drainTo", do: hd(node["from"]), else: %{"node" => i}

    takers([{id, i, sure, cells(value, id, at)}], ctx, %{}, [])
  end

  defp takers([], _ctx, _seen, found), do: Enum.reverse(found)

  defp takers([{id, i, _, _} | rest], ctx, seen, found) when is_map_key(seen, {id, i}),
    do: takers(rest, ctx, seen, found)

  defp takers([{id, i, sure, taken} | rest], ctx, seen, found) do
    seen = Map.put(seen, {id, i}, true)
    at = ctx.code[id]
    returned? = Enum.any?(numbered(at), fn {node, _} -> returns?(node, taken, id, at) end)
    given? = Enum.any?(taken, &match?({:parameter, ^id, _}, &1))
    keys = if returned? or given?, do: Map.get(ctx.keys, id, []), else: []

    up =
      for key <- keys,
          {caller, j} <- Map.get(ctx.calls, key, []),
          not is_map_key(elem(ctx.code[caller].nodes, j), "lambda"),
          do: {caller, j, sure and match?([_], ctx.runs[key]), [{:node, caller, j}]}

    # `true` for the last to get it, who surely works with it.
    cond do
      up == [] -> takers(rest, ctx, seen, [{id, i, sure, true} | found])
      works?(at, i) -> takers(up ++ rest, ctx, seen, [{id, i, sure, false} | found])
      true -> takers(up ++ rest, ctx, seen, found)
    end
  end

  defp returns?(%{"kind" => "return"} = node, taken, id, at),
    do: Enum.any?(cells(node["value"], id, at), &(&1 in taken))

  defp returns?(_node, _taken, _id, _at), do: false

  # Whether a method that returns what it takes also does something else.
  defp works?(at, taken) do
    Enum.any?(numbered(at), fn {node, i} ->
      i != taken and node["kind"] == "call" and
        not ((node["method"] || "") =~ ~r/^java\.(util|lang|time)\./)
    end)
  end

  defp name_of(node), do: node["method"] |> String.split(["#", "("]) |> Enum.at(1)

  defp alone?(puts, takers) do
    ids = Enum.map(puts, &elem(&1, 0)) ++ Enum.map(takers, &elem(&1, 0))
    match?([_], Enum.uniq(ids))
  end

  # Whether the queue is a pool: it only gets back what was taken from it, but
  # for what constructors put in.
  defp pool(puts, takes, ctx) do
    case Enum.reject(puts, fn {id, _, _, _} -> ctx.code[id].method.key =~ "#<" end) do
      [] ->
        {false, ctx}

      puts ->
        {near, ctx} = follow(for({id, _, i, _} <- takes, do: {:node, id, i}), ctx, @near)

        back? = fn {id, node, _i, _sure} ->
          node["from"]
          |> List.wrap()
          |> Enum.flat_map(&cells(&1, id, ctx.code[id]))
          |> Enum.any?(&back?(&1, near, ctx))
        end

        {Enum.all?(puts, back?), ctx}
    end
  end

  # A parameter gets back what was taken only if every call passes that: a step
  # that hands objects on to the next may get them from elsewhere.
  defp back?({:parameter, id, p} = place, near, ctx) do
    given =
      for key <- Map.get(ctx.keys, id, []),
          {caller, i} <- Map.get(ctx.calls, key, []),
          at = ctx.code[caller],
          value <- at.nodes |> elem(i) |> arguments(key, ctx) |> Enum.at(p) |> List.wrap(),
          do: cells(value, caller, at)

    is_map_key(near, place) and
      Enum.all?(given, fn cells -> Enum.any?(cells, &is_map_key(near, &1)) end)
  end

  defp back?(place, near, _ctx), do: is_map_key(near, place)

  defp class(key), do: key |> String.split("#", parts: 2) |> hd()
  defp group(pairs), do: Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))
end
