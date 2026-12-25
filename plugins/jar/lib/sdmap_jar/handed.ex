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
      `handed`. A call that gets `this` may reach what overrides the
      method further down, so its link has `dispatch: true` like any
      other.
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
      `handed`. The same holds for each element of a field that a library
      hands to a lambda or method reference (`tasks.forEach(Runnable::run)`).
    * **Passed to a method that calls it.** `run(new Task())` with
      `void run(Runnable task) { task.run(); }`: the method that passes the
      object gets a link with `handed: true` to `Task.run()`, as it has
      one to a lambda that it passes.
  """

  alias SdmapJar.Kept
  alias SdmapJavaArchive.{Descriptor, Hierarchy}

  @typedoc """
  A call that a method gains: the method called, how (`:called` through a
  library type, `:handed`, or `:dispatched` for a handed `this`), and the
  number of the method's own calls before it in the code.
  """
  @type gained :: {Hierarchy.ref(), :called | :handed | :dispatched, non_neg_integer()}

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
      kept: kept
    }

    {nodes, {gained, _seen}} =
      Enum.map_reduce(nodes, {[], MapSet.new()}, fn node, {gained, seen} ->
        {node, new} = with {node, []} <- step(node, ctx), do: kept(node, ctx)
        new = for {target, how} <- new, target != self, do: {target, how, MapSet.size(seen)}
        {node, {gained ++ new, seen(seen, node, ctx.calls)}}
      end)

    {%{flow | "nodes" => nodes}, Enum.uniq_by(gained, &elem(&1, 0))}
  end

  def flow(flow, _self, _calls, _hierarchy, _kept), do: {flow, []}

  defp seen(seen, %{"method" => key}, calls) when is_binary(key),
    do: if(MapSet.member?(calls, key), do: MapSet.put(seen, key), else: seen)

  defp seen(seen, _node, _calls), do: seen

  defp step(%{"kind" => kind, "method" => key} = node, ctx)
       when kind in ["call", "create"] and is_binary(key) and not is_map_key(node, "lambda") do
    objects = objects(node, ctx)

    with [_ | _] <- objects,
         {_class, _name, _descriptor} = ref <- ref(key) do
      on = for {:on, class, :created} <- objects, do: class

      if outside?(ctx.hierarchy, ref),
        do: called(node, ref, on, objects, ctx.hierarchy),
        else: passed(node, objects, ctx)
    else
      _ -> {node, []}
    end
  end

  defp step(node, _ctx), do: {node, []}

  # Objects that the method creates and passes to one that calls them.
  defp passed(%{"method" => key} = node, objects, ctx) do
    all =
      for {at, class, :created} when is_integer(at) <- objects,
          signature <- Kept.parameter_calls(ctx.kept, key, at),
          target <- Kept.method(ctx.hierarchy, class, signature),
          uniq: true,
          do: target

    if all == [], do: {node, []}, else: possible(node, all)
  end

  # A call through a library type on an object of a class that has the
  # method, else a call that hands the object over.
  defp called(
         %{"kind" => "call"} = node,
         {_, name, descriptor} = ref,
         [class],
         objects,
         hierarchy
       )
       when name != "<init>" do
    with {:ok, target} <- Hierarchy.resolve(hierarchy, {class, name, descriptor}),
         nil <- Hierarchy.inherited(hierarchy, target) do
      {Map.put(node, "method", key(target)), [{target, :called}]}
    else
      _ -> handed(node, ref, objects, hierarchy)
    end
  end

  defp called(node, ref, _on, objects, hierarchy), do: handed(node, ref, objects, hierarchy)

  defp handed(node, {_class, name, descriptor} = ref, objects, hierarchy) do
    types = types(descriptor)

    gained =
      for {at, class, origin} <- objects,
          at != :on or not (name == "<init>" or accessor?(name, types, descriptor)),
          as = if(at == :on, do: declarer(hierarchy, ref), else: Enum.at(types, at)),
          as != nil,
          target <- Hierarchy.handed(hierarchy, class, as),
          uniq: true do
        {target,
         if(origin == :this and Hierarchy.overridable?(hierarchy, target),
           do: :dispatched,
           else: :handed
         )}
      end

    case gained do
      [] -> {node, []}
      _ -> {Map.put(node, "handed", gained |> Enum.map(&key(elem(&1, 0))) |> Enum.sort()), gained}
    end
  end

  # A call through a library type on what the code keeps, or one that
  # hands that to a lambda or a method reference.
  defp kept(%{"kind" => "call", "method" => key, "on" => on} = node, ctx)
       when is_binary(key) and not is_map_key(node, "lambda") do
    with %{} <- on,
         {_class, _name, _descriptor} = ref <- ref(key),
         true <- outside?(ctx.hierarchy, ref) do
      case {Kept.called(ctx, on, ref), handed_on(node, ctx)} do
        {[], []} -> {node, []}
        {[], all} -> possible(node, all)
        {all, _} -> reached(node, all)
      end
    else
      _ -> {node, []}
    end
  end

  defp kept(node, _ctx), do: {node, []}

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

  # One kept lambda or object is the one called; of several, each may be.
  defp reached(node, [{class, _, _} = to]) do
    platform = if String.starts_with?(class, "java."), do: [], else: ["standard_library"]
    {node |> Map.drop(platform) |> Map.put("method", key(to)), [{to, :called}]}
  end

  defp reached(node, all), do: possible(node, all)

  defp possible(node, all),
    do: {Map.put(node, "handed", Enum.map(all, &key/1)), Enum.map(all, &{&1, :handed})}

  # A method that reads or sets a property, by the convention of its name.
  defp accessor?("set" <> _, [_], descriptor), do: String.ends_with?(descriptor, ")V")
  defp accessor?("get" <> _, [], descriptor), do: not String.ends_with?(descriptor, ")V")
  defp accessor?("is" <> _, [], descriptor), do: String.ends_with?(descriptor, ")Z")
  defp accessor?(_name, _types, _descriptor), do: false

  # The objects of classes of the source that a node gets, each with
  # where (`:on` or the number of the argument): the ones its method
  # creates, and `this` as an argument.
  defp objects(node, ctx) do
    {self, _, _} = ctx.self

    for {value, at} <- [{node["on"], :on} | Enum.with_index(List.wrap(node["from"]))],
        value <- one_of(value),
        object <- object(value, at, self, ctx.nodes),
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

  # Whether the code of a method is not in the source.
  defp outside?(hierarchy, ref) do
    case Hierarchy.resolve(hierarchy, ref) do
      {:ok, target} -> Hierarchy.inherited(hierarchy, target) != nil
      {:ambiguous, _candidates} -> false
      _ -> true
    end
  end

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
