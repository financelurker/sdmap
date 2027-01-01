# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Objects do
  @moduledoc """
  The objects in the collections and other containers of the JDK that the
  code of a source fills itself: the attribute `objects` of the
  specification, on calls and on fields.

  For `for (Port port : List.of(new PortA(), new PortB()))`, the calls of
  `List.of`, `List.iterator()` and `Iterator.next()` name the two objects.
  The same holds for `new ArrayList<>()` with its `add`, maps (their
  values), streams, tasks, queues and all else that
  `SdmapJavaArchive.Holders` knows, what a function makes (`PortA::new`),
  and what `Objects.requireNonNull` hands on, in a variable or in a private
  or final field.

  A container counts as long as the code in sight has it to itself. Lambdas
  and methods that only this code can call may get it or return it. Once it
  is stored elsewhere or passed to other code, or gets something that is
  not known, nothing is said about it. What is taken out again before the code reads the
  container (`SdmapJavaArchive.Lasting`) is not there. An object from another method is
  named by its class, and a lambda or an injected field of another one as a value of
  that method (`at`).

  A lambda or method reference that a method of the JDK gets has as
  `receives` what that method gives it (see `SdmapJavaArchive.Given`).
  """

  alias SdmapJavaArchive.{Descriptor, Given, Holders, InSight, Lasting}
  alias SdmapSdk.Parallel

  @max_rounds 8
  # The methods without parameters of an object that is a function.
  @runs ~w(call compute get)
  # Values are followed that far.
  @max_steps 20
  # A public method with more callers is not followed to them.
  @max_callers 256

  # What code of the JDK only reads.
  @reads ~r/^java\.(lang\.String\w*#|io\.|util\.(concurrent\.\w+#invoke(All|Any)\(|concurrent\.CompletableFuture#(then|accept|apply|run|allOf|anyOf)|(concurrent\.)?\w*(List|Set|Map|Queue|Deque|Stack|Vector)#(<init>|copyOf|containsAll|removeAll|retainAll|equals|addAll|putAll)|Collections#(unmodifiable|sort|reverse|shuffle|max|min|frequency)|Objects#(equals|hash|toString|isNull|nonNull|requireNonNull)))/
  # What changes a container through a part of it.
  @inside [
    "java.util.ListIterator#add(",
    "java.util.ListIterator#set(",
    "java.util.Map$Entry#setValue("
  ]

  @doc """
  Adds `"objects"` and `"receives"` to the `call` nodes of the methods,
  `"objects"` to the `create` nodes of containers, and `:objects`, the names
  of classes, to the fields that hold objects of a class that their type
  does not tell. In a `complete?` application, all callers of its public methods are in sight,
  too (see `SdmapJavaArchive.InSight`).
  """
  @spec mark([class], boolean()) :: [class]
        when class: %{
               :name => String.t(),
               :fields => [map()],
               :methods => [map()],
               optional(atom()) => term()
             }
  def mark(classes, complete? \\ false) do
    tells = tells(classes)
    in_sight = if complete?, do: InSight.read(classes), else: InSight.none()
    asked = {tells, single(classes), in_sight}
    ordered = classes |> Parallel.map(asked, &indexed/2) |> Enum.concat()
    methods = Map.new(ordered, &{&1.key, &1})
    ordered = Enum.sort_by(ordered, & &1.key)

    ctx =
      %{
        methods: methods,
        tells: tells,
        own: MapSet.new(classes, & &1.name),
        extended: MapSet.new(classes, &Map.get(&1, :super)),
        home: nil,
        known: %{},
        done: %{},
        settled?: false
      }
      |> Map.merge(fields(classes, methods, ordered))
      |> Map.merge(calls(methods, ordered))

    calls = for %{whole?: true} = at <- ordered, i <- at.gives, do: {at.key, i}

    containers =
      for({_key, %{whole?: true} = at} <- methods, i <- at.makes, do: {at.key, i}) ++
        Map.keys(ctx.users)

    # A container may get what another one holds, so a few rounds.
    # What a call that is not followed gives counts as an object only when
    # no other call can tell more any more.
    ctx =
      for settled? <- [false, true], reduce: ctx do
        ctx ->
          open = Enum.reject(containers, &is_map_key(ctx.known, &1))
          calls = Enum.reject(calls, &is_map_key(ctx.done, &1))
          filled(open, calls, %{ctx | settled?: settled?}, @max_rounds)
      end

    for c <- classes do
      %{
        c
        | methods: Enum.map(c.methods, &marked(&1, c.name, ctx)),
          fields: Enum.map(c.fields, &field(&1, c.name, ctx))
      }
    end
  end

  # What is asked of the methods of a class with code, each looked at once:
  # `makes` has the containers that a method makes and `gives` the calls of the
  # JDK whose results may be known, by node, `returns` what it returns, `writes`
  # what it writes to fields, and `calls` the nodes that call one of the methods `single`.
  defp indexed(class, {tells, single, in_sight}) do
    for m <- class.methods, code?(m) do
      flow = m.control_flow || %{"nodes" => []}
      static = for w <- flow["static_writes"] || [], do: Map.put(w, "kind", "write")
      all = Enum.with_index(flow["nodes"] ++ static)

      key = "#{class.name}##{m.name}#{m.descriptor}"

      %{
        key: key,
        class: class.name,
        in_sight?: key in in_sight.methods,
        static?: "static" in m.access,
        bridge?: "bridge" in m.access,
        hidden?: "private" in m.access or m.access -- ~w(public protected) == m.access,
        parameters: parameters(m.descriptor),
        nodes: List.to_tuple(flow["nodes"]),
        uses: uses(all),
        lasting: Lasting.read(m.control_flow),
        whole?: flow["truncated"] == false
      }
      |> Map.merge(asked(all, tells, {single, in_sight}))
    end
  end

  defp asked(nodes, tells, {single, in_sight}) do
    %{
      lost?: Enum.any?(nodes, fn {node, _i} -> lost?(node, tells) end),
      makes: for({node, i} <- nodes, makes?(node), do: i),
      gives: for({node, i} <- nodes, giving?(node, tells), do: i),
      lambdas?: Enum.any?(nodes, fn {node, _i} -> is_map_key(node, "lambda") end),
      returns: for({%{"kind" => "return"} = n, _i} <- nodes, do: n["value"]),
      writes: for({%{"kind" => "write"} = w, _i} <- nodes, do: {field_of(w), w["value"]}),
      calls: for({%{"kind" => "call", "method" => key}, i} <- nodes, key in single, do: {key, i}),
      may_run:
        for(
          {%{"kind" => "call", "method" => key}, i} <- nodes,
          is_binary(key),
          called <- InSight.run(in_sight, key),
          do: {called, i}
        )
    }
  end

  defp code?(method), do: method.access -- ~w(abstract native) == method.access

  defp field_of(write), do: {write["class"], write["field"]}

  # What each method of the JDK that the code calls gives and adds, looked up
  # once (see `SdmapJavaArchive.Holders`).
  defp tells(classes) do
    for c <- classes,
        m <- c.methods,
        %{"kind" => "call", "method" => "java." <> _ = key} <-
          (m.control_flow || %{})["nodes"] || [],
        reduce: %{} do
      %{^key => _} = tells -> tells
      tells -> Map.put(tells, key, {Holders.result(key), Holders.added(key)})
    end
  end

  defp given_by(key, tells), do: tells |> Map.get(key, {nil, nil}) |> elem(0)
  defp added_by(key, tells), do: tells |> Map.get(key, {nil, nil}) |> elem(1)

  # The methods that no other method can run instead of.
  defp single(classes) do
    declared = for(c <- classes, m <- c.methods, do: {m.name, m.descriptor}) |> Enum.frequencies()

    for c <- classes,
        m <- c.methods,
        code?(m),
        "private" in m.access or "static" in m.access or declared[{m.name, m.descriptor}] == 1,
        into: MapSet.new(),
        do: "#{c.name}##{m.name}#{m.descriptor}"
  end

  # `tasks`: the method that runs an object of a class as a function;
  # `callers`: the nodes that call a method or make a lambda of it, for the
  # methods `single`; `in_sight`: those that may run a method that is `in_sight?`.
  defp calls(methods, ordered) do
    callers = for at <- ordered, {key, i} <- at.calls, do: {key, {at, i}}
    in_sight = for at <- ordered, {key, i} <- at.may_run, do: {key, {at, i}}

    tasks =
      for {key, %{class: class, parameters: [], bridge?: false}} <- methods,
          name(key) in @runs,
          not String.ends_with?(key, ")V"),
          reduce: %{} do
        acc -> Map.update(acc, class, [key], &[key | &1])
      end

    by_key = &Enum.group_by(&1, fn {key, _at} -> key end, fn {_key, at} -> at end)
    %{callers: by_key.(callers), in_sight: by_key.(in_sight), tasks: tasks}
  end

  defp parameters(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {types, _returns}} -> types
      :error -> []
    end
  end

  # What the code writes to each private or final field, each value with its
  # method, and the methods that use each private field that holds a
  # container: only its nest of classes may.
  defp fields(classes, methods, ordered) do
    cut = for %{whole?: false} = at <- ordered, into: MapSet.new(), do: nest(at.class)

    fields =
      for c <- classes,
          nest(c.name) not in cut,
          f <- c.fields,
          f.annotations == [],
          "private" in f.access or "final" in f.access,
          do: {{c.name, f.name}, f}

    writes =
      for {_key, at} <- methods, {ref, value} <- at.writes, do: {ref, {at, value}}

    writes = Enum.group_by(writes, &elem(&1, 0), &elem(&1, 1))

    shared =
      for {{class, _name} = ref, f} <- fields,
          "private" in f.access and is_map_key(writes, ref),
          String.starts_with?(f.descriptor, ["Ljava/util/", "Ljava/lang/ThreadLocal;"]),
          do: {nest(class), ref}

    by_use = field_users(ordered, MapSet.new(shared, &elem(&1, 0)))

    users =
      for {nest, ref} <- shared, into: %{} do
        {ref, ref |> keys() |> Enum.flat_map(&Map.get(by_use, {nest, &1}, [])) |> in_order()}
      end

    %{writes: Map.take(writes, Enum.map(fields, &elem(&1, 0))), users: users}
  end

  # The methods of the `nests` that use each field, by nest and what names it.
  defp field_users(ordered, nests) do
    uses =
      for at <- ordered,
          nest = nest(at.class),
          nest in nests,
          {{kind, _} = key, _nodes} <- at.uses,
          kind in [:field, :static],
          do: {{nest, key}, at}

    Enum.group_by(uses, &elem(&1, 0), &elem(&1, 1))
  end

  defp in_order(methods), do: methods |> Enum.uniq_by(& &1.key) |> Enum.sort_by(& &1.key)

  # The nodes that use each value of a method, in the order of the code and
  # with their index: by its kind and what it names. A value that only gives
  # another one back (`future.orTimeout(…)`) stands for that one.
  defp uses(nodes) do
    {uses, _same} =
      for {node, i} <- nodes, reduce: {[], %{}} do
        {uses, same} ->
          node = same(node, same)
          keys = [node["on"], node["value"], node["from"]] |> named_in([]) |> Enum.uniq()
          {Enum.map(keys, &{&1, {node, i}}) ++ uses, gives_back(node, i, same)}
      end

    uses |> Enum.reverse() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # A container is a node or a parameter of a method, or a field.
  defp keys({kind, _} = key) when kind in [:node, :parameter], do: [key]
  defp keys({class, name}), do: [{:field, name}, {:static, class <> "#" <> name}]

  defp named_in(values, found) when is_list(values), do: Enum.reduce(values, found, &named_in/2)

  defp named_in(%{} = value, found) do
    found = if key = key(value), do: [key | found], else: found

    for key <- ~w(of one_of computed), is_map_key(value, key), reduce: found do
      found -> named_in(value[key], found)
    end
  end

  defp named_in(_value, found), do: found

  defp key(%{"node" => i}), do: {:node, i}
  defp key(%{"parameter" => p}), do: {:parameter, p}
  defp key(%{"field" => name}), do: {:field, name}
  defp key(%{"static" => key}), do: {:static, key}
  defp key(_value), do: nil

  # Whether a node calls a method of the JDK whose result may be known.
  defp giving?(%{"kind" => "call", "method" => key} = node, tells) when is_binary(key),
    do: not is_map_key(node, "lambda") and given_by(key, tells) != nil and not makes?(node)

  defp giving?(_node, _tells), do: false

  defp makes?(%{"kind" => "create", "class" => class}), do: Holders.created?(class)
  defp makes?(%{"kind" => "call", "lambda" => true}), do: false
  defp makes?(%{"kind" => "call", "method" => key}) when is_binary(key), do: Holders.empty?(key)
  defp makes?(_node), do: false

  # `known` has the objects of each container where all are known; of one
  # that a method puts into a field, only that field may have them.
  defp filled(_open, _calls, ctx, 0), do: ctx

  defp filled(open, calls, ctx, rounds) do
    {calls, results} = evaluated(calls, ctx)

    found =
      for of <- open,
          {_home, all} = objects when is_list(all) <- [fill(of, results)],
          into: %{},
          do: {of, objects}

    if found == %{} and map_size(results.done) == map_size(ctx.done),
      do: ctx,
      else:
        filled(
          Enum.reject(open, &is_map_key(found, &1)),
          calls,
          known(results, found),
          rounds - 1
        )
  end

  # `done` has the objects of the results of calls. A method uses the
  # results of the calls before it, so one pass finds a chain of them.
  defp evaluated(calls, ctx) do
    Enum.flat_map_reduce(calls, ctx, fn {key, i} = of, ctx ->
      at = ctx.methods[key]

      case result(elem(at.nodes, i), at, ctx) do
        :unknown -> {[of], ctx}
        found -> {[], put_in(ctx.done[of], found)}
      end
    end)
  end

  defp known(ctx, found), do: %{ctx | known: Map.merge(ctx.known, found)}

  defp fill({key, i}, ctx) when is_integer(i) do
    at = ctx.methods[key]
    value = %{"node" => i}

    home =
      for {%{"kind" => "write", "value" => ^value} = w, _i} <- at.uses[{:node, i}] || [],
          uniq: true,
          do: {w["class"], w["field"]}

    ctx = %{ctx | home: List.first(home)}
    first = first(elem(at.nodes, i), at, ctx, @max_steps)
    {ctx.home, both(first, added([at], {:node, i}, ctx, @max_steps))}
  end

  defp fill(ref, ctx) do
    ctx = %{ctx | home: ref}

    {nil,
     ctx.writes[ref]
     |> all(fn {at, value} -> held(value, at, ctx, @max_steps) end)
     |> both(added(ctx.users[ref], ref, ctx, @max_steps))}
  end

  defp nest(class), do: class |> String.split("$") |> hd()

  defp marked(%{control_flow: %{"truncated" => false}} = m, class, ctx) do
    case ctx.methods["#{class}##{m.name}#{m.descriptor}"] do
      %{makes: [], gives: [], lambdas?: false} -> m
      at -> marked_at(m, at, ctx)
    end
  end

  defp marked(method, _class, _ctx), do: method

  defp marked_at(%{control_flow: %{"nodes" => nodes} = flow} = m, at, ctx) do
    receives = receives(nodes, at, ctx)

    nodes =
      for {node, i} <- Enum.with_index(nodes) do
        with nil <- node["receives"] || receives[i],
             false <- is_map_key(node, "objects"),
             [_ | _] = found <- holds(node, i, at, ctx),
             [_ | _] = objects <- named(found, at, ctx) do
          Map.put(node, "objects", objects |> Enum.uniq() |> Enum.sort())
        else
          [_ | _] = values -> Map.put(node, "receives", values)
          _ -> node
        end
      end

    %{m | control_flow: %{flow | "nodes" => nodes}}
  end

  # What the result of a call of the JDK, or a container that the method
  # makes, holds.
  defp holds(node, i, at, ctx) do
    cond do
      is_map_key(node, "lambda") -> :unknown
      makes?(node) -> contents({at.key, i}, ctx)
      true -> Map.get(ctx.done, {at.key, i}, :unknown)
    end
  end

  # What each lambda gets from the method of the JDK that gets it, by its
  # node: nothing for one that several nodes use, as each may run it.
  defp receives(nodes, at, ctx) do
    uses =
      for %{} = node <- nodes,
          {value, n} <- [{node["on"], nil} | Enum.with_index(List.wrap(node["from"]))],
          %{"node" => i} <- one_of(value),
          is_map_key(elem(at.nodes, i), "lambda"),
          do: {i, {node, n}}

    for {i, uses} <- Enum.group_by(uses, &elem(&1, 0), &elem(&1, 1)),
        [sources | _] <- [for({node, n} <- uses, given = given(node)[n], do: given)],
        into: %{} do
      case uses do
        [{node, _n}] -> {i, Enum.map(sources, &value(&1, node, at, ctx))}
        _ -> {i, Enum.map(sources, fn _ -> nil end)}
      end
    end
  end

  defp given(%{"kind" => "call", "method" => key} = node)
       when is_binary(key) and not is_map_key(node, "lambda"),
       do: Given.to(key) || %{}

  defp given(_node), do: %{}

  defp one_of(%{"one_of" => values}), do: values
  defp one_of(value), do: [value]

  # A source as a value of the method; `nil` if it is not known.
  defp value(source, node, at, ctx) do
    with %{"one_of" => []} <- gives(source, node, at, ctx), do: nil
  end

  defp gives(sources, node, at, ctx) when is_list(sources) do
    values = for source <- sources, do: gives(source, node, at, ctx)

    if nil in values,
      do: nil,
      else: values |> Enum.flat_map(&one_of/1) |> any()
  end

  defp gives(:element, node, at, ctx), do: content(node["on"], at, ctx)
  defp gives({:held, n}, node, at, ctx), do: node |> argument(n) |> content(at, ctx)
  defp gives({:argument, n}, node, _at, _ctx), do: argument(node, n)

  defp gives({:returned, n}, node, at, ctx) do
    case node |> gave(n, at, ctx) |> named(at, ctx) do
      :unknown -> nil
      values -> any(values)
    end
  end

  defp gives(nil, _node, _at, _ctx), do: nil

  defp any(values) do
    case values |> Enum.uniq() |> Enum.sort() do
      [] -> %{"one_of" => []}
      [value] -> value
      values -> %{"one_of" => values}
    end
  end

  defp argument(node, n), do: node["from"] |> List.wrap() |> Enum.at(n)

  # A container that the method makes holds what the code puts there; any
  # other value tells by itself what it holds.
  defp content(%{"one_of" => values}, at, ctx) do
    values = Enum.map(values, &content(&1, at, ctx))
    if nil in values, do: nil, else: values |> Enum.flat_map(&one_of/1) |> any()
  end

  defp content(%{"node" => i} = value, at, ctx) do
    with %{"kind" => "create"} <- elem(at.nodes, i),
         found when is_list(found) <- held(value, at, ctx, @max_steps),
         objects when is_list(objects) <- named(found, at, ctx),
         do: any(objects),
         else: (_ -> value)
  end

  # What a field holds is in the field, unless that does not tell.
  defp content(%{"field" => _} = value, at, ctx) do
    with found when is_list(found) <- held(value, at, ctx, @max_steps),
         objects when is_list(objects) <- named(found, at, ctx),
         true <- Enum.any?(objects, &is_map_key(&1, "at")),
         do: any(objects),
         else: (_ -> value)
  end

  defp content(value, _at, _ctx), do: value

  # What the function that is argument `n` returns, other than what it got
  # from itself. `own` is what `:element` stands for.
  defp gave(node, n, at, ctx, own \\ nil, steps \\ @max_steps) do
    given =
      for sources <- given(node)[n] || [] do
        case List.wrap(sources) -- [{:returned, n}] do
          [] -> :unknown
          sources -> from_all(sources, node, at, ctx, own, steps - 1)
        end
      end

    node |> argument(n) |> itself(at, ctx, steps - 1) |> returned(given, ctx, steps - 1)
  end

  # The objects that come from the sources (see `SdmapJavaArchive.Holders`).
  defp from_all(nil, _node, _at, _ctx, _own, _steps), do: :unknown

  defp from_all(sources, node, at, ctx, own, steps),
    do: all(sources, &from(&1, node, at, ctx, own, steps))

  defp from(_source, _node, _at, _ctx, _own, steps) when steps <= 0, do: :unknown
  defp from(:element, node, at, ctx, nil, steps), do: held(node["on"], at, ctx, steps - 1)
  defp from(:element, _node, _at, _ctx, own, _steps), do: own

  defp from({:held, n}, node, at, ctx, _own, steps),
    do: node |> argument(n) |> held(at, ctx, steps - 1)

  defp from({:argument, n}, node, at, ctx, _own, steps),
    do: node |> argument(n) |> itself(at, ctx, steps - 1)

  defp from({:returned, n}, node, at, ctx, own, steps), do: gave(node, n, at, ctx, own, steps)

  defp from({:each_returned, n}, node, at, ctx, _own, steps),
    do: node |> argument(n) |> held(at, ctx, steps - 1) |> returned([], ctx, steps - 1)

  defp from(:called, node, at, ctx, _own, steps),
    do: node["on"] |> itself(at, ctx, steps - 1) |> returned([], ctx, steps - 1)

  defp from(:arguments, node, at, ctx, _own, steps),
    do: node |> arguments() |> all(&itself(&1, at, ctx, steps - 1))

  defp from(:results, node, at, ctx, _own, steps),
    do: node |> arguments() |> all(&held(&1, at, ctx, steps - 1))

  defp from(:values, node, at, ctx, _own, steps) do
    values = node["from"] |> List.wrap() |> Enum.drop(1) |> Enum.take_every(2)
    all(values, &itself(&1, at, ctx, steps - 1))
  end

  defp from(_source, _node, _at, _ctx, _own, _steps), do: :unknown

  defp field(field, class, ctx) do
    type = field.descriptor |> String.slice(1..-2//1) |> String.replace("/", ".")
    value = %{"static" => class <> "#" <> field.name}

    found =
      cond do
        type =~ ~r/^java\.(util\.|lang\.ThreadLocal$)/ -> held(value, nil, ctx, @max_steps)
        "static" in field.access -> resolved(value, ctx, @max_steps)
        true -> :unknown
      end

    with [_ | _] <- found,
         [_ | _] = objects <- named(found, nil, ctx),
         false <- Enum.any?(objects, &is_map_key(&1, "at")),
         names = objects |> Enum.map(& &1["class"]) |> Enum.uniq() |> Enum.sort(),
         true <- names != [type] do
      Map.put(field, :objects, names)
    else
      _ -> field
    end
  end

  # The objects as values of the method, those of others by their class.
  defp named(found, at, ctx) do
    all(found, fn
      {^at, value} when at != nil ->
        if is_map_key(value, "computed"), do: :unknown, else: [value]

      {_other, %{"class" => _} = value} ->
        [value]

      {_other, %{"static" => _} = value} ->
        value |> resolved(ctx, @max_steps - 1) |> named(nil, ctx)

      {other, %{"node" => i} = value} ->
        created(elem(other.nodes, i), other, value, ctx)

      {%{class: class}, %{"this" => true}} ->
        if class in ctx.extended, do: :unknown, else: [%{"class" => class}]

      {%{key: key}, %{"field" => _, "of" => %{"this" => true}} = value} ->
        [%{"at" => key, "value" => value}]

      {other, %{"parameter" => p}} ->
        other |> passed(p, ctx) |> named(nil, ctx)

      _ ->
        :unknown
    end)
  end

  # What the callers pass, if other code cannot call the method, and what theirs pass
  # where that is a parameter of their own, each method once.
  defp passed(at, p, ctx, seen \\ %{}) do
    callers = callers(at, ctx)
    seen = Map.put_new(seen, {at.key, p}, map_size(seen))

    if callers == [] or Enum.any?(callers, fn {_caller, node} -> node["lambda"] == true end),
      do: :unknown,
      else: all(callers, fn {caller, node} -> node |> argument(p) |> own(caller, ctx, seen) end)
  end

  defp callers(at, ctx) do
    callers =
      cond do
        at.in_sight? -> ctx.in_sight[at.key]
        at.hidden? -> ctx.callers[at.key]
        true -> nil
      end

    if at.hidden? or not match?([_ | _], Enum.drop(callers || [], @max_callers)),
      do: for({caller, i} <- callers || [], do: {caller, elem(caller.nodes, i)}),
      else: []
  end

  defp own(value, at, ctx, seen) do
    value
    |> itself(at, ctx, @max_steps)
    |> all(fn
      {other, %{"parameter" => p}}
      when map_size(seen) < @max_steps and not is_map_key(seen, {other.key, p}) ->
        passed(other, p, ctx, seen)

      {_other, %{"parameter" => _}} ->
        :unknown

      found ->
        [found]
    end)
  end

  defp created(%{"kind" => "create", "class" => class}, _at, _value, ctx),
    do: if(class in ctx.own, do: [%{"class" => class}], else: :unknown)

  defp created(%{"lambda" => true, "method" => key}, at, value, %{methods: methods})
       when is_map_key(methods, key),
       do: [%{"at" => at.key, "value" => value}]

  defp created(_node, _at, _value, _ctx), do: :unknown

  defp all(:unknown, _fun), do: :unknown

  defp all(values, fun) do
    Enum.reduce_while(values, [], fn value, acc ->
      case fun.(value) do
        :unknown -> {:halt, :unknown}
        found -> {:cont, [found | acc]}
      end
    end)
    |> case do
      :unknown -> :unknown
      found -> found |> Enum.reverse() |> Enum.concat()
    end
  end

  defp both(:unknown, _), do: :unknown
  defp both(_, :unknown), do: :unknown
  defp both(a, b), do: a ++ b

  # The objects that a value is, each with its method: `:unknown` unless
  # all are known.
  defp itself(_value, _at, _ctx, steps) when steps <= 0, do: :unknown
  defp itself(nil, _at, _ctx, _steps), do: :unknown
  defp itself(%{"constant" => _}, _at, _ctx, _steps), do: []

  defp itself(%{"one_of" => values}, at, ctx, steps),
    do: all(values, &itself(&1, at, ctx, steps - 1))

  defp itself(%{"node" => i} = value, at, ctx, _steps) do
    case ctx.done[{at.key, i}] do
      [_ | _] = found ->
        found

      nil when not ctx.settled? ->
        if giving?(elem(at.nodes, i), ctx.tells), do: :unknown, else: [{at, value}]

      _ ->
        [{at, value}]
    end
  end

  # A parameter of a lambda is what the lambda captures or gets, unless that
  # is only what any code may pass to the method that makes the lambda.
  defp itself(%{"parameter" => _} = value, at, ctx, steps) do
    with [_ | _] = found <- outer(value, at, &itself/4, ctx, steps),
         false <- Enum.any?(found, &open?/1),
         do: found,
         else: (_ -> [{at, value}])
  end

  defp itself(value, at, _ctx, _steps), do: [{at, value}]

  defp open?({at, %{"parameter" => _}}), do: not at.hidden?
  defp open?(_found), do: false

  # What a parameter of a lambda stands for, in the method that makes it.
  defp outer(%{"parameter" => p}, at, fun, ctx, steps) do
    with [{maker, i}] <- ctx.callers[at.key],
         %{"lambda" => true} = lambda <- elem(maker.nodes, i) do
      case captured(lambda, at, p) do
        {:ok, value} -> fun.(value, maker, ctx, steps - 1)
        own -> got(i, own, maker, ctx, steps - 1)
      end
    else
      _ -> :unknown
    end
  end

  defp lambda?(at, ctx) do
    case ctx.callers[at.key] do
      [{maker, i}] -> is_map_key(elem(maker.nodes, i), "lambda")
      _ -> made_here?(at.key)
    end
  end

  # The value that the lambda captures as the parameter `p` of its code, or
  # the number of the parameter past those.
  defp captured(lambda, code, p) do
    values = lambda["from"] |> List.wrap() |> Enum.drop(if(code.static?, do: 0, else: 1))
    if p < length(values), do: {:ok, Enum.at(values, p)}, else: p - length(values)
  end

  # What the lambda of node `i` gets as its parameter `n`.
  defp got(_i, _n, _at, _ctx, steps) when steps <= 0, do: :unknown

  defp got(i, n, at, ctx, steps) do
    uses =
      for {%{"kind" => "call"} = node, _i} <- at.uses[{:node, i}] || [],
          {value, k} <- Enum.with_index(List.wrap(node["from"])),
          %{"node" => ^i} <- one_of(value),
          do: {node, k}

    with [{node, k}] <- uses,
         [_ | _] = sources <- (given(node)[k] || []) |> Enum.at(n) |> List.wrap(),
         do: from_all(sources -- [{:returned, k}], node, at, ctx, nil, steps),
         else: (_ -> :unknown)
  end

  # The objects in the container that a value is.
  defp held(_value, _at, _ctx, steps) when steps <= 0, do: :unknown

  defp held(%{"one_of" => values}, at, ctx, steps),
    do: all(values, &held(&1, at, ctx, steps - 1))

  defp held(%{"field" => name, "of" => %{"this" => true}} = value, at, ctx, _steps),
    do: contents({value["in"] || at.class, name}, ctx)

  defp held(%{"static" => key}, _at, ctx, _steps), do: contents(static(key), ctx)

  defp held(%{"node" => i} = value, at, ctx, steps) do
    node = elem(at.nodes, i)

    cond do
      makes?(node) ->
        contents({at.key, i}, ctx)

      node["kind"] == "create" ->
        [{at, value}] |> returned([], ctx, steps - 1)

      true ->
        Map.get(ctx.done, {at.key, i}, :unknown)
    end
  end

  # What other methods pass is found where they call this one.
  defp held(%{"parameter" => _} = value, at, ctx, steps) do
    if lambda?(at, ctx), do: outer(value, at, &held/4, ctx, steps), else: [{at, value}]
  end

  defp held(_value, _at, _ctx, _steps), do: :unknown

  # What the constructor of a container puts there.
  defp first(%{"kind" => "create", "method" => key} = node, at, ctx, steps),
    do: key |> Holders.first() |> from_all(node, at, ctx, nil, steps)

  # Where the arguments branch, the node does not name the constructor.
  defp first(%{"kind" => "create"} = node, _at, _ctx, _steps),
    do: if(constant?(node["from"]), do: [], else: :unknown)

  defp first(_node, _at, _ctx, _steps), do: []

  defp constant?([_ | _] = values), do: Enum.all?(values, &constant?/1)
  defp constant?(%{"one_of" => values}), do: constant?(values)
  defp constant?(%{"constant" => _}), do: true
  defp constant?(_value), do: false

  defp contents(of, %{home: home} = ctx) do
    case ctx.known[of] do
      {at, objects} when at in [nil, home] -> objects
      _ -> :unknown
    end
  end

  # What the code writes to a static field; any other value is itself.
  defp resolved(%{"static" => key}, ctx, steps) when steps > 0 do
    case ctx.writes[static(key)] do
      nil -> :unknown
      writes -> all(writes, fn {at, value} -> itself(value, at, ctx, steps - 1) end)
    end
  end

  defp resolved(_value, _ctx, _steps), do: :unknown

  defp static(key), do: key |> String.split("#", parts: 2) |> List.to_tuple()

  # What the methods add to a container, `:unknown` if it leaves them.
  defp added(users, container, ctx, steps) do
    keys = keys(container)
    mine? = &(key(&1) in keys)

    all(users, fn at ->
      if at.lost?,
        do: :unknown,
        else: at |> lasting(keys) |> all(&change(&1, at, mine?, ctx, steps))
    end)
  end

  defp using(at, [key]), do: at.uses[key] || []

  defp using(at, keys) do
    keys |> Enum.flat_map(&(at.uses[&1] || [])) |> Enum.uniq() |> Enum.sort_by(&elem(&1, 1))
  end

  defp home?(%{"kind" => "write", "class" => class, "field" => name}, %{home: home}),
    do: {class, name} == home

  defp home?(_node, _ctx), do: false

  # Whether a node may change or hand on the container without the flow
  # telling that it is this one.
  defp lost?(%{"method" => "java.util." <> _ = key} = node, tells) do
    String.starts_with?(key, @inside) or
      (match?(%{"on" => nil}, node) and added_by(key, tells) != [])
  end

  defp lost?(%{"method" => key, "from" => from}, _tells) when is_binary(key),
    do: nil in from and key |> parameters_of() |> String.contains?("Ljava/util/")

  defp lost?(_node, _tells), do: false

  defp parameters_of(key), do: key |> String.split(")") |> hd()

  defp lasting(at, keys),
    do: for({_node, i} = use <- using(at, keys), at.lasting[i] != :gone, do: use)

  defp change({node, i}, at, mine?, ctx, steps) do
    from = List.wrap(node["from"])

    cond do
      not deep?(node, mine?) or home?(node, ctx) -> []
      node["kind"] == "return" -> left(at, ctx, steps)
      is_map_key(node, "lambda") -> in_lambda(node, i, at, mine?, ctx, steps)
      not is_binary(node["method"]) -> :unknown
      not mine?.(node["on"]) -> given_away(node, from, at, mine?, ctx, steps)
      deep?(%{"from" => from}, mine?) -> :unknown
      true -> node["method"] |> added_by(ctx.tells) |> from_all(node, at, ctx, [], steps)
    end
  end

  # The node with what each call that only gives a value back stands for.
  defp same(node, same) do
    for key <- ~w(on value from), is_map_key(node, key), reduce: node do
      node ->
        case node[key] do
          values when is_list(values) -> %{node | key => Enum.map(values, &same_as(&1, same))}
          value -> %{node | key => same_as(value, same)}
        end
    end
  end

  defp same_as(%{"node" => i} = value, same), do: Map.get(same, i, value)
  defp same_as(value, _same), do: value

  defp gives_back(%{"lambda" => true}, _i, same), do: same

  defp gives_back(%{"method" => "java.util.Objects#requireNonNull(" <> _} = node, i, same) do
    case node["from"] do
      [%{} = given | _] -> Map.put(same, i, given)
      _ -> same
    end
  end

  defp gives_back(%{"kind" => "call", "method" => "java." <> _ = key, "on" => %{} = on}, i, same),
    do: if(Holders.same?(key), do: Map.put(same, i, on), else: same)

  defp gives_back(_node, _i, same), do: same

  # What the callers put into a container that the method returns, if other
  # code cannot call it.
  defp left(%{hidden?: true} = at, ctx, steps) when steps > 0 do
    callers = ctx.callers[at.key] || []
    lambda? = fn {caller, i} -> is_map_key(elem(caller.nodes, i), "lambda") end

    if callers == [] or Enum.any?(callers, lambda?),
      do: :unknown,
      else: all(callers, fn {caller, i} -> added([caller], {:node, i}, ctx, steps - 1) end)
  end

  defp left(_at, _ctx, _steps), do: :unknown

  # What a lambda puts into the container that it captures, and a reference
  # to a method of it (`future::complete`).
  defp in_lambda(%{"method" => key} = node, i, at, mine?, ctx, steps) do
    from = List.wrap(node["from"])
    places = for {value, n} <- Enum.with_index(from), within?(value, mine?), do: {value, n}

    cond do
      mine?.(node["on"]) and places == [] -> referred(Holders.added(key), i, at, ctx, steps - 1)
      steps <= 0 or is_map_key(node, "on") -> :unknown
      true -> captured_in(ctx.methods[key], places, mine?, ctx, steps)
    end
  end

  defp referred([], _i, _at, _ctx, _steps), do: []
  defp referred([{:argument, 0}], i, at, ctx, steps), do: got(i, 0, at, ctx, steps)
  defp referred(_added, _i, _at, _ctx, _steps), do: :unknown

  defp captured_in(nil, _places, _mine?, _ctx, _steps), do: :unknown

  defp captured_in(code, places, mine?, ctx, steps) do
    shift = if code.static?, do: 0, else: 1

    all(places, fn {value, n} ->
      if mine?.(value), do: into(code, n - shift, ctx, steps), else: :unknown
    end)
  end

  # What a call puts into the container that it gets.
  defp given_away(%{"method" => key} = node, from, at, mine?, ctx, steps) do
    n = Enum.find_index(from, mine?)

    cond do
      n == nil ->
        :unknown

      key =~ @reads ->
        []

      name(key) == "drainTo" and n == 0 ->
        held(node["on"], at, ctx, steps - 1)

      is_map_key(ctx.callers, key) and Enum.count(from, mine?) == 1 ->
        into(ctx.methods[key], n, ctx, steps)

      true ->
        :unknown
    end
  end

  # What a method puts into the container that is its parameter `n`.
  defp into(_code, _n, _ctx, steps) when steps <= 0, do: :unknown

  defp into(%{whole?: true} = code, n, ctx, steps),
    do: added([code], {:parameter, n}, %{ctx | home: nil}, steps - div(@max_steps, 4))

  defp into(_code, _n, _ctx, _steps), do: :unknown

  # Whether a value, or one that it is made of, is the container.
  defp deep?(node, mine?),
    do: Enum.any?([node["on"], node["value"] | List.wrap(node["from"])], &within?(&1, mine?))

  defp within?(%{} = value, mine?) do
    mine?.(value) or within?(value["of"], mine?) or
      Enum.any?((value["one_of"] || []) ++ (value["computed"] || []), &within?(&1, mine?))
  end

  defp within?(_value, _mine?), do: false

  # The objects that the result of a call is one of, or holds.
  defp result(%{"method" => key} = node, at, ctx),
    do: key |> given_by(ctx.tells) |> from_all(node, at, ctx, nil, @max_steps)

  # The arguments of a call, those of an array that it fills one by one; an
  # array from elsewhere may change.
  defp arguments(%{"method" => key} = call) do
    case {key =~ "([", call["from"]} do
      {true, [%{"computed" => values}]} -> values
      {false, [_ | _] = values} -> values
      {false, nil} -> []
      _ -> :unknown
    end
  end

  # What lambdas and method references return: `PortA::new`,
  # `x -> new PortA()`, `x -> (Port) x`, with the objects `given` for each
  # of their parameters.
  defp returned(_functions, _given, _ctx, steps) when steps <= 0, do: :unknown

  defp returned(functions, given, ctx, steps) do
    all(functions, fn
      {_at, %{"static" => _} = value} ->
        value |> resolved(ctx, steps) |> returned(given, ctx, steps - 1)

      {at, %{"node" => i}} ->
        returns(elem(at.nodes, i), at, given, ctx, steps - 1)

      _ ->
        :unknown
    end)
  end

  defp returns(%{"constructor" => true, "method" => key}, _at, _given, _ctx, _steps),
    do: [{nil, %{"class" => key |> String.split("#") |> hd()}}]

  defp returns(%{"lambda" => true, "method" => key} = lambda, at, given, ctx, steps) do
    bound? = is_map_key(lambda, "on")

    case ctx.methods[key] do
      nil ->
        if not bound? and Holders.result(key) == [:element],
          do: Enum.at(given, 0, :unknown),
          else: :unknown

      code ->
        # An object that the method is called on is the first that it gets.
        first? = not (code.static? or bound? or is_map_key(lambda, "from") or made_here?(key))
        given = if first?, do: Enum.drop(given, 1), else: given
        results(code, &given_back(&1, lambda, code, {at, given}, ctx, steps))
    end
  end

  # An object of a class that is a function (`new Load()`, a `Callable`).
  defp returns(%{"kind" => "create", "class" => class}, _at, _given, ctx, steps) do
    case ctx.tasks[class] do
      [key] -> results(ctx.methods[key], &itself(&1, ctx.methods[key], ctx, steps))
      _ -> :unknown
    end
  end

  defp returns(_node, _at, _given, _ctx, _steps), do: :unknown

  # A value that a lambda returns.
  defp given_back(%{"parameter" => p} = value, lambda, code, {_at, given}, ctx, steps) do
    case captured(lambda, code, p) do
      {:ok, _} -> itself(value, code, ctx, steps)
      n -> Enum.at(given, n, :unknown)
    end
  end

  defp given_back(value, _lambda, code, {at, _given}, ctx, steps) do
    own? = match?(%{"field" => _, "of" => %{"this" => true}}, value) and code.class == at.class
    if own?, do: [{at, value}], else: itself(value, code, ctx, steps)
  end

  defp results(code, fun) do
    values = for returned <- code.returns, value <- one_of(returned), do: value
    if code.whole? and values != [], do: all(values, fun), else: :unknown
  end

  defp made_here?(key), do: String.starts_with?(name(key), "lambda$")

  defp name(key), do: key |> String.split(["#", "("]) |> Enum.at(1)
end
