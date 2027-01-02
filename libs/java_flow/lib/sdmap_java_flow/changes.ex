# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Changes do
  @moduledoc """
  What Java code changes in objects that it got from somewhere, such as those
  that a framework loads and stores again when they changed:

      Order order = orders.load(id);
      order.setStatus("PAID");

  The analyzer that asks says which calls give such an object (`source`),
  what a field of a class means to it (`field`), what it means that a
  collection in a field gets or loses elements (`collection`), and which
  calls take over an object with all that changed so far (`settles`).

  `find/3` reads the `control_flow` of the methods and gives each place that
  changes such an object, in the method that got it. It follows an object

    * through local variables, `Optional`, collections, their iterators and
      streams, and other calls of the JDK on it;
    * as what a method of the map returns, be it the object that it got or
      one that a field of its object or parameter holds (`order.getCustomer()`);
    * into the methods that are called on it or given it, however deep. The
      call is the place then. A lambda is a place of its own.

  A change is `sure` if the object surely is one that a source gave, and each
  called method that it happens in makes it on every way that ends normally
  (`SdmapReach.EveryWay`) and is the only one that the call may run. Whether
  the place itself runs, the control flow of its method tells.

  With the changes come the calls that load what a field of such an object
  holds, for a framework that fetches it when the code first needs it:

      Order order = orders.load(id);
      order.getLines().size();

  The analyzer says which calls need an object that they are called on or given
  (`uses`), and what it means for one that a field holds (`loads`). The object
  may be there already, so none is `sure`. Behind a call that loads it
  on every way, a further one does not count.

  Each method is read after those that it calls, so the work grows
  with the code. Methods that call each other are read again until nothing
  new is found, five times at most: `find/3` tells those where that was not enough.
  """

  alias SdmapJavaFlow.{Classes, Types}
  alias SdmapReach.{CalleesFirst, EveryWay}
  alias SdmapSdk.{ControlFlow, Element}

  # Of values from more places than this, the classes are not told apart.
  @max_values 10

  # Methods that call each other are read this often at most.
  @max_rounds 5

  # Calls that hand on what they are called on or given, with its elements.
  @passing ~r/^(java\.util\.|java\.lang\.Iterable#|org\.springframework\.data\.(domain|util)\.)/
  @adding ~r/^java\.util\.[\w.]+#(add|addAll|addFirst|addLast|offer|push|put|putAll|putIfAbsent|set)\(/
  @removing ~r/^java\.util\.[\w.]+#(clear|poll|pop|remove|removeAll|removeFirst|removeLast|removeIf|retainAll)\(/
  @mapping ~r/^java\.util\.[\w.]+#(map|flatMap)\(/
  @instead ~r/^java\.util\.Optional#(or|orElse|orElseGet)\(/

  @typedoc """
  What a field of an object means to the analyzer: any terms, `:open` where
  the class that declares it does not tell, but that of the object or of the
  field that holds the object may.
  """
  @type meaning :: [term()] | :open

  @typedoc """
  What the analyzer knows:

    * `source` says of a called method, by its key, whether its result (`:result`) or an
      argument (`{:argument, index}`) is such an object from there on, each
      with its class, if known, and whether that is sure; `:none` if its
      result is none, whatever the called method does;
    * `field` what it means to set the field of the class;
    * `collection` the same for a collection in the field that gets
      (`:add`) or loses (`:remove`) elements, each with whether that is sure;
    * `settles` which argument the called method takes over;
    * `uses` what kind of use the call of a method is for the object that it is
      called on (`:on`) and for those that it is given (`:given`), any terms;
    * `loads` what a use of this kind loads if the field of the class holds the object;
    * `built_in` whether a framework added the method to its class, so that what it sets is no
      change of the code that calls it.
  """
  @type knowledge :: %{
          source: (String.t() ->
                     [
                       :none
                       | {:result | {:argument, non_neg_integer()}, String.t() | nil, boolean()}
                     ]),
          field: (String.t(), String.t() -> meaning()),
          collection: (String.t(), String.t(), :add | :remove -> [{term(), boolean()}]),
          settles: (String.t() -> non_neg_integer() | nil),
          uses: (String.t() -> [{:on | :given, term()}]),
          loads: (String.t(), String.t(), term() -> [term()]),
          built_in: (Element.t() -> boolean())
        }

  @typedoc """
  A place that changes an object: the `method` and the index of its `node`,
  the `meaning` of the change (`{:loads, term}` for a call that loads something),
  and the object as a value of the method, if it is the very one that is changed.
  """
  @type change :: %{
          method: Element.t(),
          node: non_neg_integer(),
          meaning: term(),
          object: map() | nil,
          sure: boolean()
        }

  # A value is a list of `{root, held, sure?}`: the object that the method
  # got at `root` (`{:source, node, class}`, `{:parameter, index}` or `:this`),
  # or one that its field `held` (`{class, field}`) holds.

  @doc """
  The changes of the objects that sources give, by method key and node, and the
  methods calling each other of which some may be missing, sorted by key.
  """
  @spec find(Classes.t(), Types.t(), knowledge()) :: {[change()], [Element.t()]}
  def find(java, types, knowledge) do
    methods = for {_, methods} <- java.methods_of, m <- methods, nodes = nodes(m), do: {m, nodes}
    methods = Enum.sort_by(methods, fn {m, _} -> m.id end)

    called =
      for {_, nodes} <- methods, {%{"method" => _} = n, _} <- nodes, uniq: true, do: call(n)

    targets = targets(java, types, called)

    ctx =
      Map.merge(knowledge, %{
        java: java,
        types: types,
        # What the methods that a call may run do, by the call.
        known: Map.new(targets, fn {call, run} -> {call, unread(run)} end)
      })

    by_id = Map.new(methods, fn {m, _} = found -> {m.id, found} end)
    sources = for {key, _} <- called, uniq: true, into: %{}, do: {key, knowledge.source.(key)}
    groups = order(methods, targets, sources)

    # What is known about each method that one of these calls, by its key.
    keys =
      for {ids, _} <- groups,
          id <- ids,
          {%{"method" => key}, _} <- elem(by_id[id], 1),
          uniq: true,
          do: key

    facts = Map.new(keys, &{&1, facts(&1, sources[&1], knowledge)})

    ctx = Map.put(ctx, :facts, facts)

    calls =
      for {call, run} <- targets,
          m <- run,
          reduce: %{},
          do: (acc -> Map.update(acc, m.id, [call], &[call | &1]))

    {_ctx, read, open} =
      for {ids, circle?} <- groups,
          reduce: {ctx, [], []} do
        {ctx, read, open} ->
          {found, unsettled} = read_group(ids, by_id, ctx, calls, circle?)
          {learn(ctx, found, calls), found ++ read, unsettled ++ open}
      end

    read = for {method, found, _told} <- read, do: {method, found}

    changes =
      read
      |> reported(given(read), knowledge)
      |> Enum.sort_by(&{&1.method.key, &1.method.id, &1.node})

    {changes, Enum.sort_by(open, &{&1.key, &1.id})}
  end

  # The methods of a group read, and those of them that call each other and were
  # not read to the end.
  defp read_group(ids, by_id, ctx, calls, circle?) do
    rounds = if circle?, do: @max_rounds, else: 1
    {found, settled?} = read_all(ids, by_id, ctx, ctx, calls, rounds)
    {found, if(circle? and not settled?, do: Enum.map(found, &elem(&1, 0)), else: [])}
  end

  # The changes of what sources give, among all that the methods make.
  defp reported(read, given, knowledge) do
    for {method, found} <- read,
        {root, %{inside: false} = change} <- found.changes,
        {class, sure?} <- List.wrap(got(root, given[method.id] || %{})),
        change <- of_class(change, class, knowledge),
        change.meaning != :open and not match?({:uses, _}, change.meaning),
        uniq: true do
      %{
        method: method,
        node: change.node,
        meaning: change.meaning,
        object: change.object,
        sure: change.sure and sure?
      }
    end
  end

  # The nodes that may run, each with its index, or nil without any.
  defp nodes(%{attributes: %{"control_flow" => %{"nodes" => [_ | _] = nodes} = flow}}) do
    never = ControlFlow.never(flow)
    nodes = Enum.with_index(nodes)
    if Enum.empty?(never), do: nodes, else: Enum.reject(nodes, fn {_, i} -> i in never end)
  end

  defp nodes(_method), do: nil

  defp facts(key, sources, knowledge) do
    java? = String.starts_with?(key, "java.util.")

    %{
      sources: sources,
      settles: knowledge.settles.(key),
      uses: knowledge.uses.(key),
      collects:
        for({kind, calls} <- [add: @adding, remove: @removing], java?, key =~ calls, do: kind),
      gives:
        cond do
          java? and key =~ @instead -> :instead
          java? and key =~ @mapping -> :mapped
          key =~ @passing -> :same
          String.starts_with?(key, "java.util.Objects#") -> :given
          true -> nil
        end
    }
  end

  ## Which methods a call runs

  # For each call, by what it names and whether it is virtual, the methods
  # with code that may run.
  defp targets(java, types, called) do
    for {key, virtual?} = call <- called,
        [_ | _] = run <- [Types.runs(types, java, key, virtual?)],
        into: %{},
        do: {call, Enum.uniq(run)}
  end

  defp call(node), do: {node["method"], node["dispatch"] == true}

  # The methods in groups that call each other, after those that they call,
  # each with whether they lead back to themselves: those that may have an object
  # of a source, and what they call. The calls stand between them, so that many
  # that may run the same methods share the steps to these.
  defp order(methods, targets, sources) do
    steps =
      for {m, nodes} <- methods,
          into: Map.new(targets, fn {call, run} -> {call, Enum.map(run, & &1.id)} end) do
        {m.id,
         for(
           {%{"method" => _} = n, _} <- nodes,
           call = call(n),
           is_map_key(targets, call),
           uniq: true,
           do: call
         )}
      end

    given =
      for {m, nodes} <- methods,
          Enum.any?(nodes, fn {n, _} -> gives?(sources[n["method"]]) end),
          do: m.id

    callers =
      for {from, called} <- steps, to <- called, reduce: %{} do
        acc -> Map.update(acc, to, [from], &[from | &1])
      end

    above =
      for {group, _} <- CalleesFirst.order(given, callers), at <- group, into: %{}, do: {at, true}

    from = for {m, _} <- methods, is_map_key(above, m.id), do: m.id

    for {group, circle?} <- CalleesFirst.order(from, steps),
        [_ | _] = ids <- [Enum.filter(group, &is_binary/1)],
        do: {ids, circle?}
  end

  defp gives?(nil), do: false
  defp gives?(sources), do: sources != [] and sources != [:none]

  # Reads methods that call each other again, with what was found before,
  # until they do nothing new; whether that was so.
  defp read_all(ids, by_id, around, ctx, calls, rounds, before \\ nil) do
    found =
      for id <- ids do
        {method, nodes} = by_id[id]
        found = read(method, nodes, around)
        {method, found, told(method, found, around)}
      end

    settled? = tolds(found) == before

    if rounds == 1 or settled?,
      do: {found, settled?},
      else: read_all(ids, by_id, learn(ctx, found, calls), ctx, calls, rounds - 1, tolds(found))
  end

  defp tolds(found), do: Enum.map(found, &elem(&1, 2))

  defp learn(ctx, found, calls) do
    for {method, _found, told} <- found, call <- Map.get(calls, method.id, []), reduce: ctx do
      ctx -> update_in(ctx.known[call], &learnt(&1, told))
    end
  end

  ## What the methods that a call may run do

  defp unread(run) do
    only = if match?([_], run), do: hd(run)

    %{
      only: only,
      unread: length(run),
      silent?: false,
      returns: [],
      changes: %{},
      settles: [],
      keeps: %{}
    }
  end

  # What a method tells its callers. What it does to an object counts only for
  # an object that its parameter may take: a call of `update(E)` of a generic
  # base class with an `Order` does not run the `update(Customer)` of another
  # class below.
  defp told(method, found, ctx) do
    takes = takes(method, ctx)

    roots = [
      :this
      | for({_, i} <- Enum.with_index(method.attributes["parameters"] || []), do: {:parameter, i})
    ]

    settled = settled(method, found.settles)
    built_in? = ctx.built_in.(method)

    %{
      returns: found.returns,
      changes:
        for(
          {root, c} <- summary(method, found.changes),
          not built_in? or match?({kind, _} when kind in [:uses, :loads], c.meaning),
          do: {root, narrower(c.takes, takes[root], ctx), c}
        ),
      settles: settled,
      keeps: for(root <- roots -- settled, do: {root, takes[root]})
    }
  end

  defp learnt(known, told) do
    %{
      known
      | unread: known.unread - 1,
        silent?: known.silent? or told.returns == [],
        returns: together(told.returns, known.returns),
        changes:
          for(
            {root, type, c} <- told.changes,
            reduce: known.changes,
            do: (acc -> by_type(acc, root, type, %{c | takes: type}))
          ),
        settles: Enum.uniq(told.settles ++ known.settles),
        keeps:
          for(
            {root, type} <- told.keeps,
            reduce: known.keeps,
            do: (acc -> by_type(acc, root, type, true))
          )
    }
  end

  # What the methods return, that of many as one.
  defp together([], known), do: known
  defp together(value, known) when length(known) < @max_values, do: [value | known]

  defp together(value, known) do
    all = for {root, held, _} <- Enum.concat([value | known]), do: {alike(root, 0), held, false}
    [Enum.uniq(all)]
  end

  defp alike({:source, node, _class}, at), do: {:source, at || node, nil}
  defp alike(root, _at), do: root

  defp by_type(map, root, type, what),
    do:
      Map.update(map, root, %{type => [what]}, fn types ->
        Map.update(types, type, [what], &[what | &1])
      end)

  # The types of the object and the parameters of a method; `nil` if any object
  # may be one. The bridge of a generic method takes what that method takes.
  defp takes(method, ctx) do
    types =
      with true <- "bridge" in Map.get(method.attributes, "access", []),
           name = Classes.method_name(method),
           %{"method" => key} <-
             Enum.find(
               method.attributes["control_flow"]["nodes"],
               &(is_binary(&1["method"]) and &1["method"] =~ "##{name}(")
             ),
           %Element{} = own <- Classes.method(ctx.java, key) do
        own.attributes["parameters"]
      else
        _ -> method.attributes["parameters"]
      end

    for {type, i} <- Enum.with_index(types || []),
        into: %{this: class(owner(method.key), ctx)},
        do: {{:parameter, i}, class(type, ctx)}
  end

  # A class of the map: an object of a class below may implement an interface.
  defp class(name, ctx) do
    case Types.own(ctx.types, name) do
      %{interface: false, subtypes: below} when is_list(below) -> name
      _ -> nil
    end
  end

  defp narrower(nil, type, _ctx), do: type
  defp narrower(type, nil, _ctx), do: type

  defp narrower(one, other, ctx),
    do: if(one in Types.get(ctx.types, other).supertypes, do: other, else: one)

  # The class that the code takes the result of a node for when it calls
  # methods on it, `nil` if these are of classes that no object can have both.
  defp used_as(nodes, ctx) do
    for {%{"method" => key, "on" => %{"node" => n}}, _} <- nodes,
        class = class(owner(key), ctx),
        class != nil,
        reduce: %{},
        do: (acc -> Map.update(acc, n, class, &common(&1, class, ctx)))
  end

  # The class that the type of the called object says for the result of a
  # generic method: `Order` for `orders.get(id)` of `OrderService extends Service<Order>`.
  defp declared(ctx, i) do
    with %{"method" => key, "receiver" => receiver} <- elem(ctx.nodes, i),
         %{attributes: %{"generic_returns" => type}} <- Classes.method(ctx.java, key),
         do: Classes.bound(ctx.java, receiver, owner(key), type),
         else: (_ -> nil)
  end

  defp common(nil, _class, _ctx), do: nil

  defp common(known, class, ctx) do
    narrow = narrower(known, class, ctx)
    if Enum.all?([known, class], &(&1 in Types.get(ctx.types, narrow).supertypes)), do: narrow
  end

  # What counts for an object of the class, if known, among what is known by
  # the type that a method takes.
  defp fitting(by_type, nil, _ctx), do: Enum.concat(Map.values(by_type))

  defp fitting(by_type, class, ctx) do
    type = Types.get(ctx.types, class)

    for name <- [nil | type.supertypes] ++ type.subtypes,
        found <- Map.get(by_type, name, []),
        do: found
  end

  # The class of an object, if it is known.
  defp class_of({:source, _, class}, nil, ctx), do: class && class(class, ctx)
  defp class_of(root, nil, ctx), do: ctx.takes[root]

  defp class_of(_root, {class, field}, ctx) do
    with %{attributes: %{"fields" => fields}} <- ctx.java.types[class],
         %{"type" => type} <- Enum.find(fields, &(&1["name"] == field)) do
      class(type, ctx)
    else
      _ -> nil
    end
  end

  ## One method

  defp read(method, nodes, ctx) do
    ctx =
      Map.merge(ctx, %{
        method: method,
        # All nodes, by index.
        nodes: List.to_tuple(method.attributes["control_flow"]["nodes"]),
        takes: takes(method, ctx),
        used_as: used_as(nodes, ctx)
      })

    start = %{
      values: %{},
      read: %{},
      changes: [],
      settles: [],
      returned: [],
      lambdas: [],
      # The nodes of objects that a source got as an argument: they are new.
      new: MapSet.new()
    }

    found =
      Enum.reduce(nodes, start, fn {node, i}, state -> step(node, i, ctx, state) end)

    until = taken_over(method, found.settles)

    %{
      found
      | changes:
          for(
            {root, c} <- first(found.changes, method),
            not (c.own and c.node < Map.get(until, root, -1)),
            do: {root, c}
          )
    }
    |> Map.put(:returns, returns(found.returned))
  end

  defp step(%{"kind" => "return"} = node, _i, ctx, state),
    do: %{state | returned: [value(node["value"], ctx, state) | state.returned]}

  defp step(%{"kind" => "write", "field" => field, "class" => class} = node, i, ctx, state) do
    object = value(node["of"], ctx, state)

    change = %{
      meaning: nil,
      field: {class, field},
      own: true,
      sure: true,
      inside: false,
      takes: nil
    }

    changed(state, object, node["of"], i, meant(ctx.field.(class, field), change), ctx)
  end

  defp step(%{"kind" => kind, "method" => key} = node, i, ctx, state)
       when kind in ["call", "create"] do
    known = ctx.known[call(node)]
    facts = ctx.facts[key]
    sources = if node["lambda"], do: [], else: facts.sources

    state
    |> collected(node, facts.collects, i, ctx)
    |> used(node, facts.uses, i, ctx)
    |> called(node, known, i, ctx)
    |> settled_at(node, known, facts.settles, i, ctx)
    |> lambda(node, known, ctx)
    |> put_result(i, result(node, facts.gives, known, sources, i, ctx, state), ctx)
    |> given_over(node, sources, ctx)
  end

  defp step(%{"kind" => "read", "field" => field, "class" => class} = node, _i, _ctx, state),
    do: %{state | read: Map.put(state.read, {field, node["of"]}, class)}

  defp step(_node, _i, _ctx, state), do: state

  defp put_result(state, _i, [], _ctx), do: state

  defp put_result(state, i, value, ctx) do
    declared = declared(ctx, i)

    value =
      for {root, held, sure?} <- value do
        case root do
          {:source, n, class} when held == nil ->
            {{:source, n, of(declared, class, ctx) || ctx.used_as[i]}, held, sure?}

          {:source, n, nil} ->
            {{:source, n, ctx.used_as[i]}, held, sure?}

          _ ->
            {root, held, sure?}
        end
      end

    %{state | values: Map.put(state.values, i, Enum.uniq(value))}
  end

  # The more special one of the class that the type of a call says and that
  # of the object that its code gives, which is another object's if none is.
  defp of(nil, class, _ctx), do: class
  defp of(declared, nil, _ctx), do: declared

  defp of(declared, class, ctx),
    do: if(declared in Types.get(ctx.types, class).supertypes, do: class, else: declared)

  # What a call gives.
  defp result(%{"kind" => "create"} = node, gives, _known, _sources, _i, ctx, state),
    do: if(gives == :same, do: node |> all_given(ctx, state) |> unsure(), else: [])

  defp result(%{"lambda" => true}, _gives, _known, _sources, _i, _ctx, _state), do: []

  defp result(node, gives, known, sources, i, ctx, state) do
    found = for {:result, class, sure?} <- sources, do: {{:source, i, class}, nil, sure?}

    cond do
      found != [] -> found
      :none in sources -> []
      node["same_as"] -> value(node["same_as"], ctx, state)
      known -> returned(node, known, i, ctx, state)
      gives -> passed_on(gives, node, i, ctx, state)
      true -> []
    end
  end

  # What a call without code in the map gives of what it is given.
  defp passed_on(:instead, node, _i, ctx, state),
    do: joined([value(node["on"], ctx, state), all_given(node, ctx, state)])

  defp passed_on(:mapped, node, i, ctx, state), do: mapped(node, i, ctx, state)

  defp passed_on(:same, %{"on" => on}, _i, ctx, state) when on != nil,
    do: value(on, ctx, state)

  defp passed_on(_gives, node, _i, ctx, state), do: all_given(node, ctx, state)

  defp all_given(node, ctx, state),
    do: node |> Map.get("from", []) |> Enum.flat_map(&value(&1, ctx, state)) |> few()

  # What the lambda that is given returns for each element.
  defp mapped(node, i, ctx, state) do
    for %{"node" => n} <- node["from"] || [],
        %{"lambda" => true} = lambda <- [elem(ctx.nodes, n)],
        value <- returned(lambda, ctx.known[call(lambda)], i, ctx, state),
        do: value
  end

  defp returned(_node, nil, _i, _ctx, _state), do: []

  defp returned(node, known, i, ctx, state) do
    {this, given} = arguments(node, known.only)

    values =
      for returns <- known.returns do
        for {root, held, sure?} <- returns,
            value <- passed(root, held, sure?, this, given, i, ctx, state),
            do: value
      end

    joined(if known.unread > 0 or known.silent?, do: [[] | values], else: values)
  end

  defp passed({:source, _, class}, held, sure?, _this, _given, i, _ctx, _state),
    do: [{{:source, i, class}, held, sure?}]

  defp passed(root, held, sure?, this, given, _i, ctx, state) do
    for {above, at, certain?} <- value(argument(root, this, given), ctx, state),
        do: {above, held || at, sure? and certain?}
  end

  # The object and the parameters of the method that a node runs. A lambda
  # gets what it captures before what the call gives it that runs it.
  defp arguments(%{"lambda" => true} = node, callee) do
    from = node["from"] || []
    receives = node["receives"] || []
    # One of several methods is virtual, so it is neither static nor a lambda.
    access = if callee, do: Map.get(callee.attributes, "access", []), else: []

    cond do
      "static" in access -> {nil, from ++ receives}
      node["on"] -> {node["on"], from ++ receives}
      "synthetic" in access -> {List.first(from), Enum.drop(from, 1) ++ receives}
      true -> {List.first(receives), Enum.drop(receives, 1)}
    end
  end

  defp arguments(node, _callee), do: {node["on"], node["from"] || []}

  defp argument(:this, this, _given), do: this
  defp argument({:parameter, i}, _this, given), do: Enum.at(given, i)

  ## Values

  defp value(%{"this" => true}, _ctx, _state), do: [{:this, nil, true}]
  defp value(%{"parameter" => i}, _ctx, _state), do: [{{:parameter, i}, nil, true}]
  defp value(%{"node" => n}, _ctx, state), do: Map.get(state.values, n, [])

  defp value(%{"field" => field, "of" => of} = value, ctx, state) do
    class = value["in"] || state.read[{field, of}]
    for {root, _held, sure?} <- value(of, ctx, state), do: {root, {class, field}, sure?}
  end

  defp value(%{"one_of" => values}, ctx, state),
    do: values |> Enum.map(&value(&1, ctx, state)) |> joined()

  defp value(%{"computed" => values}, ctx, state),
    do: values |> Enum.map(&value(&1, ctx, state)) |> joined() |> unsure()

  defp value(_value, _ctx, _state), do: []

  # One of several values: sure only if each is one that a source gave.
  defp joined([value]), do: few(value)

  defp joined(values) do
    all? = Enum.all?(values, &match?([{{:source, _, _}, _, true} | _], &1))
    values = values |> Enum.concat() |> few()
    if all?, do: values, else: unsure(values)
  end

  defp unsure(value), do: for({root, held, _} <- value, do: {root, held, false})

  defp few(value) do
    value = Enum.uniq(value)

    if length(value) > @max_values,
      do: Enum.uniq(for {root, held, _} <- value, do: {alike(root, nil), held, false}),
      else: value
  end

  defp returns([]), do: []
  defp returns(values), do: values |> Enum.reverse() |> Enum.uniq() |> joined()

  ## Changes

  defp meant(:open, change), do: [%{change | meaning: :open}]
  defp meant(meanings, change), do: for(m <- meanings, do: %{change | meaning: m, field: nil})

  # A collection of the object that gets or loses elements.
  defp collected(state, %{"on" => on}, [_ | _] = kinds, i, ctx) do
    for kind <- kinds,
        {root, {class, field}, sure?} when class != nil <- value(on, ctx, state),
        {meaning, certain?} <- ctx.collection.(class, field, kind),
        reduce: state do
      state ->
        change = %{
          meaning: meaning,
          field: nil,
          own: false,
          sure: sure? and certain?,
          inside: false,
          takes: nil
        }

        add(state, root, change, nil, i)
    end
  end

  defp collected(state, _node, _kinds, _i, _ctx), do: state

  # Calls that need what they are called on or given.
  defp used(state, %{"lambda" => true}, _uses, _i, _ctx), do: state

  defp used(state, node, uses, i, ctx) do
    for {what, kind} <- uses,
        value <- if(what == :on, do: List.wrap(node["on"]), else: node["from"] || []),
        {root, held, _} <- value(value, ctx, state),
        use = %{
          meaning: {:uses, kind},
          field: nil,
          own: false,
          sure: false,
          inside: false,
          takes: nil
        },
        reduce: state,
        do: (state -> changed(state, [{root, held, false}], nil, i, [use], ctx))
  end

  # What the called methods change in what they are given.
  defp called(state, _node, nil, _i, _ctx), do: state

  defp called(state, node, known, i, ctx) do
    {this, given} = arguments(node, known.only)
    only? = known.only != nil and not is_map_key(node, "lambda")
    inside? = known.only != nil and body?(node, known.only)

    for {root, by_type} <- Enum.sort(known.changes),
        argument = argument(root, this, given),
        argument != nil,
        {above, held, sure?} <- value(argument, ctx, state),
        change <- fitting(by_type, class_of(above, held, ctx), ctx),
        change = %{change | sure: change.sure and only?, inside: inside?},
        change <-
          if(root == :this,
            do: of_class(change, node["receiver"] || owner(node["method"]), ctx),
            else: [change]
          ),
        reduce: state,
        do: (state -> changed(state, [{above, held, sure?}], argument, i, [change], ctx))
  end

  # A field whose class did not tell what it means, on an object of `class`.
  defp of_class(%{meaning: :open, field: {_, field}} = change, class, ctx) when class != nil do
    case ctx.field.(class, field) do
      :open -> [change]
      meanings -> meant(meanings, change)
    end
  end

  defp of_class(change, _class, _ctx), do: [change]

  defp changed(state, value, argument, i, changes, ctx) do
    for {root, held, sure?} <- value,
        change <- changes,
        change <- held_by(change, held, root, ctx),
        not (is_map_key(change, :through) and new?(root, state)),
        reduce: state do
      state ->
        object = if change.own and held == nil, do: argument
        add(state, root, %{change | sure: change.sure and sure?}, object, i)
    end
  end

  # A parameter may be what a field of an object of the caller holds.
  defp held_by(%{meaning: {:uses, _}} = use, nil, {:parameter, _}, _ctx), do: [use]
  defp held_by(%{meaning: {:uses, _}}, nil, _root, _ctx), do: []

  defp held_by(%{meaning: {:uses, kind}} = use, {class, field}, _root, ctx) do
    for loaded <- if(class, do: ctx.loads.(class, field, kind), else: []),
        do: Map.merge(use, %{meaning: {:loads, loaded}, takes: nil, through: nil, inside: false})
  end

  defp held_by(%{meaning: {:loads, _}} = load, held, _root, _ctx),
    do: [Map.merge(load, %{takes: if(held == nil, do: load.takes), through: held})]

  defp held_by(change, {class, field}, _root, ctx) when class != nil do
    if change.meaning == :open,
      do:
        for(
          c <- meant(ctx.field.(class, field), change),
          c.meaning != :open,
          do: %{c | takes: nil}
        ),
      else: [%{change | own: false, takes: nil}]
  end

  defp held_by(change, nil, {:source, _, class}, ctx), do: of_class(change, class, ctx)
  defp held_by(change, nil, _root, _ctx), do: [change]
  defp held_by(change, _held, _root, _ctx), do: [%{change | own: false, takes: nil}]

  defp new?({:source, node, _class}, state), do: node in state.new
  defp new?(_root, _state), do: false

  # Of the calls that load the same thing, those with no other one before them.
  defp first(changes, method) do
    {loads, changes} = Enum.split_with(changes, &match?({_, %{meaning: {:loads, _}}}, &1))

    first =
      for {_, found} <- Enum.group_by(loads, fn {root, l} -> {root, l.through, l.meaning} end),
          nodes = Enum.uniq(for {_, l} <- found, do: l.node),
          nodes = EveryWay.first(method.attributes["control_flow"], nodes),
          load <- found,
          elem(load, 1).node in nodes,
          do: load

    first ++ changes
  end

  defp add(state, root, change, object, i) do
    change = Map.merge(change, %{object: object, node: i})
    %{state | changes: [{root, change} | state.changes]}
  end

  # What a method changes in its object and its parameters, for its callers.
  defp summary(method, changes) do
    changes
    |> Enum.reject(&match?({{:source, _, _}, _}, &1))
    |> Enum.group_by(fn {root, c} -> {root, c.meaning, c.field, c.own, c.takes} end, &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {{root, meaning, field, own, takes}, found} ->
      sure = for c <- found, c.sure, do: c.node
      sure? = sure != [] and EveryWay.passes?(method.attributes["control_flow"], sure)

      {root,
       %{meaning: meaning, field: field, own: own, sure: sure?, inside: false, takes: takes}}
    end)
  end

  ## Objects that a call takes over

  defp settled_at(state, %{"lambda" => true}, _known, _argument, _i, _ctx), do: state

  defp settled_at(state, node, known, argument, i, ctx) do
    own =
      for index <- List.wrap(argument),
          {root, nil, _} <- value(Enum.at(node["from"] || [], index), ctx, state),
          do: root

    settles = for root <- own ++ below(node, known, ctx, state), do: {root, i}
    %{state | settles: settles ++ state.settles}
  end

  # What each method takes over that the call may run with such an object.
  defp below(node, %{unread: 0} = known, ctx, state) do
    for root <- known.settles,
        {above, nil, _} <- value(argument(root, node["on"], node["from"] || []), ctx, state),
        fitting(Map.get(known.keeps, root, %{}), class_of(above, nil, ctx), ctx) == [],
        do: above
  end

  defp below(_node, _known, _ctx, _state), do: []

  defp settled(method, settles) do
    for {root, nodes} when not is_tuple(root) or elem(root, 0) == :parameter <-
          settles |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> Enum.sort(),
        EveryWay.passes?(method.attributes["control_flow"], nodes),
        do: root
  end

  # For each object that calls take over, the last node before which a change
  # is taken over on every way.
  defp taken_over(method, settles) do
    for {root, nodes} <- Enum.group_by(settles, &elem(&1, 0), &elem(&1, 1)), into: %{} do
      nodes = nodes |> Enum.uniq() |> Enum.sort()
      {root, last_passed(method.attributes["control_flow"], nodes, 0, length(nodes))}
    end
  end

  # Each way that passes one of the nodes from `n` on passes one of those from
  # any smaller number on, so half of them can be left out at each step.
  defp last_passed(flow, nodes, low, high) when low < high do
    middle = div(low + high, 2)

    if EveryWay.passes?(flow, Enum.drop(nodes, middle)),
      do: last_passed(flow, nodes, middle + 1, high),
      else: last_passed(flow, nodes, low, middle)
  end

  defp last_passed(_flow, _nodes, 0, _high), do: -1
  defp last_passed(_flow, nodes, low, _high), do: Enum.at(nodes, low - 1)

  # From here on, the argument is an object that a source gave.
  defp given_over(state, node, sources, ctx) do
    for {{:argument, index}, class, sure?} <- sources,
        %{"node" => n} <- [Enum.at(node["from"] || [], index)],
        reduce: state do
      state ->
        new = if state.values[n] in [nil, []], do: MapSet.put(state.new, n), else: state.new
        put_result(%{state | new: new}, n, [{{:source, n, class}, nil, sure?}], ctx)
    end
  end

  ## Lambdas

  # What a lambda is given, with what its parameters are for it.
  defp lambda(state, node, %{only: %Element{} = callee}, ctx) do
    if body?(node, callee) do
      {_this, given} = arguments(node, callee)

      parameters =
        for {argument, i} <- Enum.with_index(given),
            [_ | _] = value <- [value(argument, ctx, state)],
            do: {i, value}

      %{state | lambdas: [{callee.id, parameters} | state.lambdas]}
    else
      state
    end
  end

  defp lambda(state, _node, _known, _ctx), do: state

  # Whether the node makes a lambda with this body, no method reference.
  defp body?(%{"lambda" => true}, callee),
    do: "synthetic" in Map.get(callee.attributes, "access", [])

  defp body?(_node, _callee), do: false

  # The parameters of lambdas that are objects which a source gave to the
  # method that makes the lambda, the outer ones first.
  defp given(read) do
    lambdas = for {method, %{lambdas: [_ | _] = l}} <- read, into: %{}, do: {method.id, l}

    # `read` has a method before what it calls.
    for {method, _} <- read, {id, parameters} <- Map.get(lambdas, method.id, []), reduce: %{} do
      given ->
        found =
          for {i, value} <- parameters,
              {root, held, sure?} <- value,
              {class, certain?} <- List.wrap(got(root, given[method.id] || %{})),
              into: %{},
              do: {i, {if(held == nil, do: class), sure? and certain?}}

        if found == %{}, do: given, else: Map.update(given, id, found, &Map.merge(&1, found))
    end
  end

  # The class of an object that a source gave, and whether it surely did, or nil.
  defp got({:source, _, class}, _given), do: {class, true}
  defp got({:parameter, i}, given), do: given[i]
  defp got(:this, _given), do: nil

  defp owner(key), do: key |> String.split("#", parts: 2) |> hd()
end
