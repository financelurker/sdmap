# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Handed do
  @moduledoc """
  The calls of a method that its bytecode does not name: of the methods of
  an object that it gives to code outside the source.

  A library calls back: `executor.execute(new Task())` runs `Task.run()`,
  and `new Mailer().start()` runs `Mailer.run()` if `Mailer` is a
  `Thread`. The method names neither `run`. Its control flow tells where
  an object goes (the `on` and `from` of its nodes), so two rules read it:

    * **Handed over.** A call or constructor whose code is not in the
      source (unresolved, or inherited from a library type) gets an object
      of a class of the source: one that the method creates or `this`, as
      an argument whose parameter has a library type other than
      `java.lang.Object`, or one that the method creates as the object the
      call is made on, unless the call reads or sets a property by its
      name (`getName()`, `isOpen()`, `setName(value)`). The code there may
      call the methods of the object
      that may override or implement a method of a library type (see
      `SdmapJavaArchive.Hierarchy.handed/3`). The method gets a `calls`
      link with `handed: true` to each, and the node names them as
      `handed`. Of a method of the JDK that is known to run them on the
      one object that it gets (see `SdmapJavaArchive.Hooks`), the links
      are plain, and what it does not run has none. A call that gets
      `this` may reach what overrides the method further down, so its
      link has `dispatch: true` like any other.
    * **Called through a library type.** A call that names a method of a
      library type and is made on an object that the method creates, the
      class of which has the method in the source:
      `Supplier<String> names = new Loader(); names.get()` calls
      `Loader.get()`. The method gets a plain `calls` link, and the node
      names the method of the class.

    * **Kept.** A call that names a method of a library type and is made
      on a field, on what calls on the field give, or on what a method of
      the source returns, where the code of the source keeps lambdas,
      method references or objects that implement the method (see
      `SdmapJar.Kept`): `handlers.get(key).accept(event)` calls what
      `handlers.put(key, this::first)` or `handlers.put(key, new Audit())`
      puts there. With one, the method gets a plain `calls` link and the
      node names its code; with several, which one runs is not known, so
      each gets a link with `handed: true` and the node names them as
      `handed`. Where one method is sure, this rule comes before the first, as no library gets
      the arguments. If a key that the code names picks one of them (see
      `SdmapJar.Keyed`), this one alone is called, and of a key that a caller
      gives the node says what it `picks`. The same holds for each element of a field that a library
      hands to a lambda or method reference (`tasks.forEach(Runnable::run)`).
    * **Held by an object of a library.** A call on a field whose object got
      code of the source when it was made or later (`new Thread(this::work)`,
      `changes.addPropertyChangeListener(λ)`), unless its name says that it
      reads, takes or drops something, and a call that gets what a field or
      a collection keeps (`names.sort(ORDER)`, `invokeAll(List.of(new Job()))`)
      may run that code: links with `handed: true`.
    * **Passed to a method that calls it, or hands it over.**
      `run(new Task())` with `void run(Runnable task) { task.run(); }` or
      `{ executor.execute(task); }`: the method that passes the object gets a
      link with `handed: true` to `Task.run()`, as it has one to a lambda
      that it passes. The second holds over several methods. So it is with what
      the code keeps in a field: `run(this.task)`.
  """

  alias SdmapJar.Kept
  alias SdmapJavaArchive.{Callbacks, Concurrent, Descriptor, Hierarchy, Hooks, Lasting}

  # Calls by whose names an object of a library runs none of its code.
  @still ~r/^(add|await|bind|cancel|clear|close|contains|equals|has|install|interrupt|is[A-Z]|join|listen|on[A-Z]|register|remove|set|shutdown|size|subscribe|toString|unregister|unsubscribe|with)/

  # Calls that take back what they get.
  @takes_back ~r/^(cancel|deregister|remove|unregister|unsubscribe)/

  # A node does not say of more keys what each picks: every method with such a call would hold
  # them all.
  @max_picks 256

  @typedoc """
  A call that a method gains: the method called, how (`:called` through a
  library type, `:virtual` for one that a class may override, `:handed`, or
  `:dispatched` for a handed one that a class may override), and the number
  of the method's own calls before it in the code.
  """
  @type gained ::
          {Hierarchy.ref(), :called | :virtual | :handed | :dispatched, non_neg_integer()}

  @doc """
  The control flow of a method of `class` with what the rules add to its
  nodes, and the calls the method gains, in the order of the code. `calls`
  are the keys of the methods that its own calls resolve to, `kept` the
  lambdas that the source keeps in fields.
  """
  @spec flow(map() | nil, Hierarchy.ref(), [String.t()], Hierarchy.t(), Kept.t()) ::
          {map() | nil, [gained()]}
  def flow(%{"nodes" => nodes} = flow, self, calls, hierarchy, kept) do
    ctx = %{
      nodes: List.to_tuple(nodes),
      self: self,
      calls: MapSet.new(calls),
      hierarchy: hierarchy,
      kept: kept,
      lasting: Lasting.read(flow),
      starts: starts(nodes)
    }

    {nodes, {gained, _seen}} =
      nodes
      |> Enum.with_index()
      |> Enum.map_reduce({[], MapSet.new()}, fn {node, at}, {gained, seen} ->
        kept = kept(node, ctx)

        {node, new} =
          with {node, []} <- own(kept, node, ctx),
               {node, []} <- started(node, at, ctx),
               {_node, []} <- kept,
               {node, []} <- stored(node, ctx),
               do: passed_on(node, ctx)

        {node, new} = implied(node, new)
        new = for {target, how} <- new, target != self, do: {target, how, MapSet.size(seen)}
        {node, {gained ++ new, seen(seen, node, ctx.calls)}}
      end)

    # What one call surely runs is not only possible because of another one.
    sure =
      for {target, how, _} <- gained, how in [:called, :virtual], into: MapSet.new(), do: target

    gained = Enum.reject(gained, fn {to, how, _} -> how == :handed and to in sure end)
    {%{flow | "nodes" => on_picked(nodes, ctx)}, Enum.uniq_by(gained, &elem(&1, 0))}
  end

  def flow(flow, _self, _calls, _hierarchy, _kept), do: {flow, []}

  # A call that reaches one method of the source for sure: no library gets its arguments, but
  # that method may call the objects among them or hand them over.
  defp own({node, [{_target, :called}] = called}, _node, ctx) do
    {node, passed} = passed(node, objects(node, ctx), ctx)
    {node, called ++ passed}
  end

  defp own(_kept, node, _ctx), do: {node, []}

  # The nodes whose object the method starts, each with the first node that
  # does: `new Thread(new Job()).start()`.
  defp starts(nodes) do
    for {%{"on" => %{"node" => i}, "method" => key}, at} when is_binary(key) <-
          Enum.with_index(nodes),
        {class, name, _descriptor} <- [ref(key)],
        Hooks.starts?(class, name),
        reduce: %{},
        do: (starts -> Map.put_new(starts, i, at))
  end

  defp seen(seen, %{"method" => key}, calls) when is_binary(key),
    do: if(MapSet.member?(calls, key), do: MapSet.put(seen, key), else: seen)

  defp seen(seen, _node, _calls), do: seen

  # What a thread gets runs where the method starts it.
  defp started(%{"on" => %{"node" => i}} = node, at, ctx) when is_map_key(ctx.starts, i) do
    with ^at <- ctx.starts[i],
         {%{"handed" => handed}, new} <- step(elem(ctx.nodes, i), i, ctx) do
      {Map.put(node, "handed", handed), new}
    else
      _ -> step(node, at, ctx)
    end
  end

  defp started(node, at, ctx) do
    case step(node, at, ctx) do
      {%{"handed" => _}, _new} when is_map_key(ctx.starts, at) -> {node, []}
      step -> step
    end
  end

  # What a call by reflection runs (see `SdmapJavaArchive.Reflection`).
  defp step(%{"reached" => keys} = node, _at, _ctx) do
    how =
      case {node["dispatch"], node["handed"]} do
        {nil, nil} -> :called
        {true, nil} -> :virtual
        {nil, _} -> :handed
        {true, _} -> :dispatched
      end

    {Map.delete(node, "reached"), for(key <- keys, do: {ref(key), how})}
  end

  defp step(%{"kind" => kind, "method" => key} = node, at, ctx)
       when kind in ["call", "create"] and is_binary(key) and not is_map_key(node, "lambda") do
    objects = objects(node, ctx)

    with [_ | _] <- objects,
         {_class, _name, _descriptor} = ref <- ref(key) do
      on = for {:on, class, :created} <- objects, do: class

      if Kept.outside?(ctx.hierarchy, ref),
        do:
          node
          |> called(ref, on, objects, {ctx.hierarchy, is_map_key(ctx.starts, at)})
          |> around(on, declared(node, ref, ctx)),
        else: passed(node, objects, ctx)
    else
      _ -> declared(node, ref(key), ctx)
    end
  end

  defp step(node, _at, _ctx), do: {node, []}

  # What a task runs, and what its executor runs around it.
  defp around(called, on, {_node, around}) when on != [] or around == [], do: called

  defp around({node, ran}, [], {%{"handed" => _}, around}) do
    {before, behind} =
      Enum.split_with(around, fn {{_, name, _}, _} -> name == "beforeExecute" end)

    all = before ++ ran ++ behind
    {Map.put(node, "handed", for({target, _how} <- all, uniq: true, do: key(target))), all}
  end

  # What the JDK runs of an object that the method did not make, as the class of the
  # source tells that the call names: `pool.execute(task)` runs the `afterExecute` of an
  # own `ThreadPoolExecutor`.
  defp declared(%{"kind" => "call"} = node, {class, name, _descriptor} = ref, ctx)
       when name != "<init>" do
    with base when base != nil <- Hierarchy.base(ctx.hierarchy, class),
         {_sure, _possible} = runs <- Hooks.runs(base, name),
         true <- Kept.outside?(ctx.hierarchy, ref),
         [_ | _] = found <- ctx.hierarchy |> Hierarchy.handed(class, base) |> hooked(runs) do
      gained = for {target, sure?} <- found, do: {target, if(sure?, do: :virtual, else: :handed)}
      {Map.put(node, "handed", Enum.sort(for {target, _} <- found, do: key(target))), gained}
    else
      _ -> {node, []}
    end
  end

  defp declared(node, _ref, _ctx), do: {node, []}

  # What Java runs at the node by itself (see `SdmapJavaArchive.Implied`).
  defp implied(%{"implied" => implied} = node, gained) do
    new =
      for {ref, dispatch?} <- implied, do: {ref, if(dispatch?, do: :dispatched, else: :handed)}

    handed = Enum.map(new, &key(elem(&1, 0))) -- [node["method"]]
    handed = Enum.uniq(handed ++ (node["handed"] || []))
    node = Map.delete(node, "implied")

    # Java runs them before the call itself.
    {if(handed == [], do: node, else: Map.put(node, "handed", handed)), new ++ gained}
  end

  defp implied(node, gained), do: {node, gained}

  # Objects that the method creates and passes to one that calls them or
  # hands them to a library.
  defp passed(%{"method" => key} = node, objects, ctx) do
    all =
      for {at, class, :created} when is_integer(at) <- objects,
          use <- Kept.parameter_uses(ctx.kept, key, at),
          target <- passed_to(ctx.hierarchy, class, use),
          uniq: true,
          do: target

    if all == [], do: {node, []}, else: possible(node, all)
  end

  # The method that the call runs on an object of the class, or what the
  # library runs of the object if it has the code (`task.fork()`) or gets it.
  defp passed_to(hierarchy, class, {:given, type}), do: Hierarchy.handed(hierarchy, class, type)

  defp passed_to(hierarchy, class, signature) do
    [name, args] = String.split(signature, "(", parts: 2)
    descriptor = "(" <> args
    types = types(descriptor)

    with [] <- Kept.method(hierarchy, class, signature),
         as = declarer(hierarchy, {class, name, descriptor}),
         true <- runs?(name, types, descriptor, as),
         do: Hierarchy.handed(hierarchy, class, as),
         else: (
           [_ | _] = own -> own
           _ -> []
         )
  end

  # A call through a library type on an object of a class that has the
  # method, else a call that hands the object over.
  defp called(
         %{"kind" => "call"} = node,
         {_, name, _descriptor} = ref,
         [class],
         objects,
         {hierarchy, _started?} = context
       )
       when name != "<init>" do
    case own_method(hierarchy, class, ref) || own_method(hierarchy, class, Callbacks.default(ref)) do
      nil -> handed(node, ref, objects, context)
      target -> {Map.put(node, "method", key(target)), [{target, :called}]}
    end
  end

  defp called(node, ref, _on, objects, context), do: handed(node, ref, objects, context)

  # The method with the name and descriptor of `ref` that the source has for the class.
  defp own_method(_hierarchy, _class, nil), do: nil

  defp own_method(hierarchy, class, {_, name, descriptor}) do
    with {:ok, target} <- Hierarchy.resolve(hierarchy, {class, name, descriptor}),
         nil <- Hierarchy.inherited(hierarchy, target),
         do: target,
         else: (_ -> nil)
  end

  defp handed(node, {_class, _name, descriptor} = ref, objects, {hierarchy, _} = context) do
    types = types(descriptor)

    gained =
      for {at, _class, origin} = object <- objects,
          as = if(at == :on, do: declarer(hierarchy, ref), else: Enum.at(types, at)),
          as != nil,
          {target, sure?} <- run(object, as, ref, types, context),
          uniq: true do
        {target, how(origin, target, sure? and not one_of?(node, at), hierarchy)}
      end

    # A call may surely run a method on one object, and possibly on another.
    keys = for {target, _how} <- gained, uniq: true, do: key(target)
    {if(keys == [], do: node, else: Map.put(node, "handed", Enum.sort(keys))), gained}
  end

  defp how(origin, target, sure?, hierarchy) do
    cond do
      origin == :this and Hierarchy.overridable?(hierarchy, target) -> :dispatched
      sure? -> :called
      true -> :handed
    end
  end

  # The methods of an object that a call runs, each with whether it does so
  # in any case.
  defp run({at, class, origin}, as, {_, name, descriptor} = ref, types, {hierarchy, started?}) do
    runs = hooks(at, class, ref, hierarchy, started?)

    # Of what is only declared, just what surely runs counts.
    if (origin == :declared and runs == nil) or
         (at == :on and runs == nil and (name == "<init>" or accessor?(name, types, descriptor))),
       do: [],
       else: hierarchy |> Hierarchy.handed(class, as) |> hooked(runs)
  end

  # What the JDK runs of the object that a call is made on, or gets.
  defp hooks(:on, class, {_class, name, _descriptor}, hierarchy, _started?),
    do: hierarchy |> Hierarchy.base(class) |> Hooks.runs(name)

  defp hooks(at, _class, {_declared, name, _descriptor} = ref, hierarchy, started?) do
    class = declarer(hierarchy, ref)
    key = key(put_elem(ref, 0, class))

    cond do
      (started? and name == "<init>") or Hooks.runner?(class, name) or Concurrent.runs?(key, at) ->
        {:tasks, Hooks.tasks()}

      Callbacks.methods(key) != [] ->
        {:tasks, Callbacks.methods(key)}

      true ->
        nil
    end
  end

  # Whether the call gets one of several values there.
  defp one_of?(node, :on), do: is_map_key(node["on"], "one_of")
  defp one_of?(node, at), do: node["from"] |> Enum.at(at) |> is_map_key("one_of")

  # The methods with whether the call surely runs them.
  defp hooked(targets, nil), do: Enum.map(targets, &{&1, false})

  defp hooked(targets, {:tasks, sure}),
    do: Enum.map(targets, fn {_, name, _} = target -> {target, name in sure} end)

  defp hooked(targets, {sure, possible}) do
    for {_, name, _} = target <- targets,
        name in sure or name in possible,
        do: {target, name in sure}
  end

  # A call through a library type on what the code keeps, or one that
  # hands that to a lambda or a method reference.
  defp kept(%{"kind" => "call", "method" => key, "on" => on} = node, ctx)
       when is_binary(key) and not is_map_key(node, "lambda") do
    with %{} <- on,
         {_class, _name, _descriptor} = ref <- ref(key),
         true <- Kept.outside?(ctx.hierarchy, ref) do
      by_key(node, ref, ctx) || by_field(node, ref, ctx)
    else
      _ -> {node, []}
    end
  end

  defp kept(node, _ctx), do: {node, []}

  defp by_field(%{"on" => on} = node, ref, ctx) do
    called = with [] <- Kept.called(ctx, on, ref), do: called_by_default(ctx, on, ref)

    case {called, handed_on(node, ctx)} do
      {[], []} -> {node, []}
      {[], all} -> possible(node, all)
      {all, _} -> reached(node, all, Kept.other?(ctx, on))
    end
  end

  defp called_by_default(ctx, on, ref) do
    other = Callbacks.default(ref)
    if other, do: Kept.called(ctx, on, other), else: []
  end

  # A call on what a key picks (`SdmapJar.Keyed`): of a known key its code alone. What tells
  # another one stands at the node, for those who know what a caller gives.
  defp by_key(node, {class, _, _} = ref, ctx) do
    # A call of the map itself runs none of what is in it by its key.
    case if(not String.ends_with?(class, "Map"), do: Kept.picks(ctx, node["on"])) do
      {{:constant, key}, entries} ->
        with %{^key => entry} <- entries,
             [to] <- Kept.code(ctx, entry, ref),
             do: reached(node, [to], false),
             else: (_ -> nil)

      {{:tests, value}, entries} when map_size(entries) in 2..@max_picks ->
        of = for {key, entry} <- entries, to <- Kept.code(ctx, entry, ref), do: {key, key(to)}
        by_test(node, value, Enum.sort(of))

      _ ->
        nil
    end
  end

  defp by_test(_node, _value, []), do: nil

  defp by_test(node, value, of) do
    {node, new} = possible(node, of |> Enum.map(&ref(elem(&1, 1))) |> Enum.uniq())
    {picking(node, value, of), new}
  end

  defp picking(node, value, of) do
    of = for {key, runs} <- of, do: %{"is" => key, "runs" => runs}
    Map.put(node, "picks", %{"tests" => value, "of" => of})
  end

  # A call of a method of the source on an object that a key picks: the calls with what tells
  # the key, and those that look a known one up with the class of the object.
  defp on_picked(nodes, %{kept: %{picks: none}}) when none == %{}, do: nodes

  defp on_picked(nodes, ctx) do
    found =
      for {%{"kind" => "call", "method" => key, "on" => %{} = on} = node, i} <-
            Enum.with_index(nodes),
          not is_map_key(node, "lambda") and not is_map_key(node, "picks"),
          {_, _, _} = ref <- [ref(key)],
          not Kept.outside?(ctx.hierarchy, ref),
          {told, entries} <- [Kept.picks(ctx, on)],
          one <- picked_at(told, entries, {node, i, on}),
          into: %{},
          do: one

    if found == %{},
      do: nodes,
      else: for({node, i} <- Enum.with_index(nodes), do: Map.merge(node, found[i] || %{}))
  end

  defp picked_at({:constant, key}, entries, {_node, _i, %{"node" => at}}) do
    for %{^key => {:object, class, _how}} <- [entries],
        do: {at, %{"objects" => [%{"class" => class}]}}
  end

  defp picked_at({:tests, value}, entries, {node, i, _on})
       when map_size(entries) in 2..@max_picks do
    of = for {key, entry} <- entries, runs = Kept.object(entry), do: {key, runs}
    if length(of) == map_size(entries), do: [{i, picking(node, value, Enum.sort(of))}], else: []
  end

  defp picked_at(_told, _entries, _at), do: []

  # A call of a library that may run code which a field keeps: the code in
  # the object it is made on, or in what it gets.
  defp stored(%{"kind" => "call", "method" => key} = node, ctx)
       when is_binary(key) and not is_map_key(node, "lambda") do
    with {_class, name, descriptor} = ref <- ref(key),
         true <- Kept.outside?(ctx.hierarchy, ref) do
      types = types(descriptor)

      type = declarer(ctx.hierarchy, ref)

      held =
        if runs?(name, types, descriptor, type),
          do: Kept.held(ctx, node["on"], type),
          else: []

      given =
        for {value, as} <- Enum.zip(List.wrap(node["from"]), types),
            as not in ["java.lang.Object", "java.lang.Object[]"] and not (name =~ @takes_back),
            target <- Kept.given(ctx, value, as),
            do: target

      case Enum.uniq(held ++ given) do
        [] ->
          {node, []}

        all ->
          {node, new} = possible(node, all)
          sure? = held == [] and runs_all?(ref, node, ctx)
          {node, if(sure?, do: Enum.map(all, &{&1, :called}), else: new)}
      end
    else
      _ -> {node, []}
    end
  end

  defp stored(node, _ctx), do: {node, []}

  # What a field keeps, passed to a method of the source that calls it or hands it over.
  defp passed_on(%{"kind" => "call", "method" => key, "from" => from} = node, ctx)
       when is_binary(key) and is_list(from) and not is_map_key(node, "lambda") do
    all =
      for {%{"field" => _} = value, at} <- Enum.with_index(from),
          use <- Kept.parameter_uses(ctx.kept, key, at),
          target <- used(ctx, value, use),
          uniq: true,
          do: target

    if all == [], do: {node, []}, else: possible(node, all)
  end

  defp passed_on(node, _ctx), do: {node, []}

  defp used(ctx, value, {:given, type}), do: Kept.given(ctx, value, type)

  defp used(ctx, value, signature) do
    [name, args] = String.split(signature, "(", parts: 2)
    Kept.called(ctx, value, {nil, name, "(" <> args})
  end

  # Whether the call runs each object of a list: `pool.invokeAll(List.of(new Job()))`.
  defp runs_all?({class, name, _}, %{"from" => [%{"node" => i} | _]}, ctx)
       when i < tuple_size(ctx.nodes) do
    with true <- Hooks.runner?(class, name),
         %{"method" => "java.util.List#of(" <> _, "from" => tasks} <- elem(ctx.nodes, i) do
      Enum.all?(tasks, &(object(&1, 0, nil, ctx.nodes) != []))
    else
      _ -> false
    end
  end

  defp runs_all?(_ref, _node, _ctx), do: false

  # `get()` of a `ThreadLocal` makes its value, `get(key)` of a map runs nothing.
  defp runs?("get", types, _descriptor, type),
    do: types == [] or not String.ends_with?(type, "Map")

  defp runs?("await", _types, _descriptor, "java.util.concurrent.CyclicBarrier"), do: true

  defp runs?(name, types, descriptor, _type),
    do: not (name =~ @still or accessor?(name, types, descriptor))

  # What the lambdas and method references that a call gets call on what
  # it hands them: `tasks.forEach(Runnable::run)`, `tasks.forEach(t -> t.run())`.
  defp handed_on(%{"on" => on} = node, ctx) do
    for %{"node" => i} <- List.wrap(node["from"]),
        i < tuple_size(ctx.nodes),
        %{"lambda" => true, "method" => key} = lambda <- [elem(ctx.nodes, i)],
        {class, name, descriptor} <- [ref(key)],
        captured = length(List.wrap(lambda["from"])),
        signature <- [name <> descriptor | Kept.parameter_calls(ctx.kept, key, captured)],
        [name, args] = String.split(signature, "(", parts: 2),
        target <- Kept.called(ctx, on, {class, name, "(" <> args}, :element),
        uniq: true,
        do: target
  end

  # One kept lambda or object is the one called, unless something else may be there; of
  # several, each may be.
  defp reached(node, [{class, _, _} = to], false) do
    platform = if String.starts_with?(class, "java."), do: [], else: ["standard_library"]
    {node |> Map.drop(platform) |> Map.put("method", key(to)), [{to, :called}]}
  end

  defp reached(node, all, _other?), do: possible(node, all)

  defp possible(node, all),
    do: {Map.put(node, "handed", Enum.map(all, &key/1)), Enum.map(all, &{&1, :handed})}

  # A method that reads or sets a property, by the convention of its name.
  defp accessor?("set" <> _, [_], descriptor), do: String.ends_with?(descriptor, ")V")
  defp accessor?("get" <> _, [], descriptor), do: not String.ends_with?(descriptor, ")V")
  defp accessor?("is" <> _, [], descriptor), do: String.ends_with?(descriptor, ")Z")
  defp accessor?(_name, _types, _descriptor), do: false

  # The objects of classes of the source that a node gets, each with
  # where (`:on` or the number of the argument): the ones its method
  # creates, `this` as an argument, and the task that a field or parameter declared
  # with its class holds.
  defp objects(node, ctx) do
    {self, _, _} = ctx.self

    for {value, at} <- [{node["on"], :on} | Enum.with_index(List.wrap(node["from"]))],
        value <- one_of(value),
        object <- object(value, at, self, ctx.nodes) ++ task(value, at, ctx),
        do: object
  end

  defp one_of(%{"one_of" => values}) when is_list(values), do: values
  defp one_of(value), do: [value]

  defp object(%{"node" => i}, at, _self, nodes) when i < tuple_size(nodes) do
    case elem(nodes, i) do
      %{"kind" => "create", "class" => class} -> [{at, class, :created}]
      _ -> []
    end
  end

  defp object(%{"this" => true}, at, self, _nodes) when at != :on, do: [{at, self, :this}]
  defp object(_value, _at, _self, _nodes), do: []

  defp task(%{"field" => field, "of" => %{"this" => true}} = value, at, ctx) when at != :on do
    in_class = value["in"] || elem(ctx.self, 0)
    for class <- Map.get(ctx.kept.tasks, {in_class, field}, []), do: {at, class, :declared}
  end

  defp task(%{"parameter" => n}, at, %{self: {_, _, descriptor}} = ctx) when at != :on do
    type = descriptor |> types() |> Enum.at(n)
    for class <- Map.get(ctx.kept.tasks, type, []), do: {at, class, :declared}
  end

  defp task(_value, _at, _ctx), do: []

  # The library type that declares a method whose code is not in the
  # source, as far as the hierarchy tells: the first, if several may.
  defp declarer(hierarchy, {class, _name, _descriptor} = ref) do
    case Hierarchy.inherited(hierarchy, ref) || Hierarchy.library_types(hierarchy, ref) do
      [type | _] -> type
      {_kind, [type | _]} -> type
      nil -> class
    end
  end

  defp types(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {parameters, _returns}} -> parameters
      :error -> []
    end
  end

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"

  defp ref(key) do
    with [class, rest] <- String.split(key, "#", parts: 2),
         [name, args] <- String.split(rest, "(", parts: 2) do
      {class, name, "(" <> args}
    end
  end
end
