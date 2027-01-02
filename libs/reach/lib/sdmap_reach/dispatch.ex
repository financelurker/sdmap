# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Dispatch do
  @moduledoc """
  What a dispatched call (a `call` node with `dispatch: true`) may run:
  for each class of the map that the object may be of, the method that
  runs for it. Activities and sequences take the branches of a call from
  here, so that they show the same ones.

  The object of a call is of the call's `receiver` (or, without one, of
  the class of the method it resolves to) or of a class below it. Each
  such class that may have objects (no interface, not abstract) runs the
  nearest method with code that it declares or inherits among the method
  and those that override or implement it (see
  `implementations/2`). A lambda or method reference that
  implements the method is a target of its own, with no class.

  An interface that a component represents counts as such a class too, and
  its methods without code as methods with code: a framework makes the
  object, such as the repository that Spring Data provides (see `made/2`).
  Code that another class of the component has for the method comes first.

  Where the map shows which object of the caller the call is made on, two
  facts narrow the classes. The object comes from a field of `this`, from
  a getter of `this` or another method of `this` that is an injection
  point, or from calls of methods outside the map that start there
  (`ports.iterator().next()`, `provider.getObject()`, `map.get(key)`,
  `list.stream().filter(…).findFirst().orElseThrow()`), as the call's `on`
  and the `on` and `from` of those calls tell; an argument counts unless
  its type cannot hold the object. Where one of several values is used
  (`one_of`), all of them must be known.

    * **Beans.** If the `injects` link of the object's class (or, for a
      method of a super class, of the classes below it) names the beans
      at that field or method (`points`), the call runs for exactly
      those: their classes, or the function of a lambda that is a bean.
      A point without `beans` narrows nothing. Without a point, if the
      class gets the field's type injected, the field holds beans: only
      classes that a `component` represents, and no lambdas. A narrowing
      that leaves no target does not apply. A bean that represents several
      classes, as the bean of a Spring Data repository represents its
      interface and the classes with the code of its fragments, runs the
      methods of each of them: those classes count wherever the interface
      does. So do the classes that the bean's link names in `runs`, which
      several beans may share.
    * **Type arguments.** If the field's generic type gives the receiver
      type arguments (`Converter<String, Integer>`), a class that
      implements or extends the receiver with other ones is left out.
      Type variables and wildcards narrow nothing.

  Where the map shows every place that may make the object (`new PortA()`,
  a lambda, also through a branch, a method that returns it, a private or
  final field without annotations, or a field that names its `objects`),
  the call runs for those classes
  and lambdas alone, before the facts above. A parameter of a private
  method, or of a constructor of a class that is no bean, is what all its
  callers pass, if the map shows them all, and one that a method returns
  what its caller passes; what a call takes out of a collection that only
  code in sight fills is one of its `objects`.

  In the body of a lambda, a call whose object the map does not place is
  narrowed by the field read on the line that creates the lambda, before
  it (`strategies.get(key)` in
  `Optional.ofNullable(strategies.get(key)).map(s -> s.run(in))`): the
  lambda's parameter usually comes from there.

  A call on no field and no known receiver, in a method that creates
  lambdas that implement the called method itself, is made on one of
  them: its targets are those lambdas alone.

  A call on `this` (a call node with `this: true`) is made on an object
  of the caller's class, or of the class given as `this` when the caller
  runs for an object of that class (see `variants/1`): no lambda.

  Everything is a pure function of the elements and links; targets are
  sorted by the key of their class (a lambda's: where it is), then
  of their method.
  """

  alias SdmapReach.Unread
  alias SdmapSdk.{ControlFlow, Element, Parallel}

  # The fields of a class with more of them are looked up by their names.
  @few_fields 16
  # A method or constructor with more callers is not followed.
  @max_callers 16

  @typedoc "The index of a map that `targets/5` needs."
  @type t :: %{
          by_id: %{String.t() => Element.t()},
          classes: %{String.t() => Element.t()},
          children: %{String.t() => [String.t()]},
          parents: %{String.t() => [String.t()]},
          beans: MapSet.t(String.t()),
          made: MapSet.t(String.t()),
          together: %{String.t() => [String.t()]},
          injects: MapSet.t({String.t(), String.t()}),
          points: %{{String.t(), String.t(), String.t()} => [String.t()] | nil},
          functions: %{String.t() => Element.t()},
          implementations: %{String.t() => [Element.t()]},
          called: %{String.t() => called()},
          fields: %{String.t() => %{String.t() => map()}},
          dispatching: %{String.t() => true},
          handing: [String.t()],
          places: %{{String.t(), String.t(), map()} => group()},
          groups: %{group() => [{String.t() | nil, String.t()}]},
          created: %{String.t() => {String.t(), non_neg_integer()}},
          written: %{{String.t(), String.t()} => [{String.t(), map() | nil}]},
          passed: %{String.t() => [{String.t(), non_neg_integer()}]},
          cut: MapSet.t(String.t()),
          growing: %{{String.t(), String.t()} => [String.t()]}
        }

  # What the calls of a method share: the lambdas among its implementations
  # with their keys, the other ones with code by the key of their class, and
  # whether there is one implementation alone, which is no lambda.
  @typep called :: %{
           lambdas: [Element.t()],
           keys: MapSet.t(String.t()),
           owners: %{String.t() => Element.t()},
           one?: boolean()
         }

  # Places in the code whose calls run the same share the number of their
  # targets; 0 is no target. The targets are kept as the key of the class and
  # the id of the method, so that a copy of the index holds no element once
  # for each group.
  @typep group :: non_neg_integer()

  @typedoc "A target: the class of the object (nil for a lambda) and the method that runs."
  @type target :: {Element.t() | nil, Element.t()}

  # The links along which code is entered from outside.
  @entries ["exposes", "listens", "handles"]

  # Nodes that end the evaluation of the call's receiver, walking back.
  @boundaries ["decision", "merge", "return", "throw", "initial"]

  @doc """
  The index of the elements and links, with the implementations of
  `implementations/2`.
  """
  @spec index([Element.t()], [SdmapSdk.Link.t()], %{String.t() => [Element.t()]}) :: t()
  def index(elements, links, implementations),
    do: index(read(elements), by_type(links), by_id(elements), implementations)

  @doc """
  The same index with what `implementations/2` finds, for a caller that has
  the elements by their ids. With `shared?`, elements and links go to other
  processes without a copy, and these find the targets.
  """
  @spec index_of([Element.t()], [SdmapSdk.Link.t()], %{String.t() => Element.t()}, boolean()) ::
          t()
  def index_of(elements, links, by_id, shared? \\ false) do
    read = read(elements)
    links = by_type(links)
    index(read, links, by_id, implementations(read, links, by_id), shared?)
  end

  defp index(read, links, by_id, implementations, shared? \\ false) do
    %{classes: classes, functions: functions} = read
    # A key that several sources have counts for the last of them.
    last? = &(functions[&1.key].id == &1.id)
    counted = &(functions |> Map.take(for m <- &1, last?.(m), do: m.key) |> Map.values())

    {beans, together} = beans(links.represents, by_id, classes)
    made = made(links.represents, by_id)
    children = children(classes, by_id, links.above)
    parents = for {super, subs} <- children, sub <- subs, do: {sub, super}
    injects = for l <- links.injects, into: MapSet.new(), do: {l.from, l.to}

    points =
      for %{from: from, attributes: %{"points" => points}} <- links.injects,
          %{} = point <- List.wrap(points),
          kind <- ["field", "method"],
          is_binary(point[kind]),
          into: %{},
          do: {{from, kind, point[kind]}, point["beans"]}

    index = %{
      by_id: by_id,
      classes: classes,
      children: children,
      parents: Enum.group_by(parents, &elem(&1, 0), &elem(&1, 1)),
      beans: beans,
      made: made,
      together: together,
      injects: injects,
      points: points,
      functions: functions,
      implementations: implementations,
      places: %{},
      groups: %{},
      dispatching: Map.new(read.dispatching, &{&1.id, true}),
      handing: read.handing |> counted.() |> Enum.map(& &1.id),
      created: read.creating |> counted.() |> created(functions),
      written: read.writing |> counted.() |> written(),
      passed: read.own |> counted.() |> passed(links.calls, by_id, beans),
      cut: read.cut |> counted.() |> cut(),
      growing: %{}
    }

    index |> with_called() |> placed(shared?)
  end

  # The classes of the beans, and the other classes that a bean of each
  # class represents or runs.
  defp beans(links, by_id, classes) do
    represented =
      for l <- links,
          match?(%Element{type: "component"}, by_id[l.from]),
          match?(%Element{type: "unit"}, by_id[l.to]),
          do: {l.from, l.to, for(key <- l.attributes["runs"] || [], classes[key], do: key)}

    beans =
      for {_bean, id, runs} <- represented,
          id <- [id | Enum.map(runs, &classes[&1].id)],
          into: MapSet.new(),
          do: id

    # The other classes that the bean of each class represents, sorted.
    together =
      for {_bean, [_, _ | _] = ids} <- Enum.group_by(represented, &elem(&1, 0), &elem(&1, 1)),
          keys = ids |> Enum.map(&by_id[&1].key) |> Enum.sort(),
          key <- keys,
          into: %{},
          do: {key, keys -- [key]}

    # And those that it runs besides, also where another bean does so too.
    together =
      for {_bean, id, [_ | _] = runs} <- represented, reduce: together do
        together -> Map.update(together, by_id[id].key, runs, &Enum.uniq(&1 ++ runs))
      end

    {beans, together}
  end

  # The links that count here, by what they say.
  defp by_type(links) do
    found = %{above: [], represents: [], injects: [], calls: []}

    links
    |> Enum.reverse()
    |> Enum.reduce(found, fn %{type: type} = l, found ->
      case type do
        "calls" -> %{found | calls: [l | found.calls]}
        t when t in ["implements", "overrides"] -> %{found | above: [l | found.above]}
        "represents" -> %{found | represents: [l | found.represents]}
        "injects" -> %{found | injects: [l | found.injects]}
        _ -> found
      end
    end)
  end

  # The classes and functions by key, and which functions have what a step
  # looks for, so that none goes through all code again: `bridges`, those
  # that code alone calls (`own`), those with a truncated flow (`cut`), and
  # those with nodes that make a dispatched call, create a lambda, write a
  # field, or hand over objects.
  defp read(elements) do
    found = %{
      classes: [],
      functions: [],
      bridges: [],
      own: [],
      cut: [],
      dispatching: [],
      creating: [],
      writing: [],
      handing: []
    }

    found = Enum.reduce(elements, found, &read/2)

    %{
      found
      | classes: found.classes |> Enum.reverse() |> Map.new(),
        functions: found.functions |> Enum.reverse() |> Map.new()
    }
  end

  defp read(%Element{type: "unit"} = class, found),
    do: %{found | classes: [{class.key, class} | found.classes]}

  defp read(%Element{type: "function", attributes: a} = m, found) do
    %{found | functions: [{m.key, m} | found.functions]}
    |> with_one(:bridges, m, bridge?(m))
    |> with_one(:own, m, own?(m))
    |> with_one(:cut, m, a["control_flow"]["truncated"] == true)
    |> then(&Enum.reduce(flow_nodes(a), &1, fn node, found -> read(node, m, found) end))
  end

  defp read(_element, found), do: found

  defp read(%{"kind" => "call"} = node, m, found) do
    found
    |> with_one(:dispatching, m, node["dispatch"] == true)
    |> with_one(:creating, m, node["lambda"] == true)
    |> with_one(:handing, m, match?(%{"handed" => [_, _ | _]}, node))
  end

  defp read(%{"kind" => "write"}, m, found), do: with_one(found, :writing, m, true)
  defp read(_node, _m, found), do: found

  defp with_one(found, _what, _m, false), do: found

  defp with_one(found, what, %{id: id} = m, true) do
    case found do
      %{^what => [%{id: ^id} | _]} -> found
      %{^what => methods} -> %{found | what => [m | methods]}
    end
  end

  @doc false
  # The index with these elements in place of those with the same ids, which
  # differ in nothing that it was built from.
  @spec replace(t(), %{String.t() => Element.t()}) :: t()
  def replace(index, elements) do
    new = fn %{id: id} = m -> Map.get(elements, id, m) end

    %{
      index
      | by_id: Map.merge(index.by_id, elements),
        functions:
          for(
            {_, %{id: id, key: key} = m} <- elements,
            index.functions[key].id == id,
            do: {key, m}
          )
          |> Enum.into(index.functions),
        implementations:
          Map.new(index.implementations, fn {id, ms} -> {id, Enum.map(ms, new)} end)
    }
    |> with_called()
  end

  @doc false
  # The index with these elements in place of those with the same ids, whose flows have
  # other edges, and with the links that stay without these; nil if another
  # index would come of that than `replace/2` makes.
  @spec relinked(t(), %{String.t() => Element.t()}, [SdmapSdk.Link.t()], [SdmapSdk.Link.t()]) ::
          t() | nil
  def relinked(index, elements, links, gone) do
    same_nodes? =
      Enum.all?(elements, fn {id, %{attributes: %{"control_flow" => flow}}} ->
        old = index.by_id[id].attributes["control_flow"]
        flow["nodes"] == old["nodes"] and flow["truncated"] == old["truncated"]
      end)

    if same_nodes? and Enum.all?(gone, &unread?(&1, index)) and same_passed?(index, links, gone),
      do: replace(index, elements)
  end

  # Whether the index has nothing of a link but, for a call, where a method is called from.
  defp unread?(%{type: "calls", from: from}, index), do: not bridge?(index.by_id[from])

  defp unread?(%{type: type}, _index),
    do: type not in ["implements", "overrides", "represents", "injects", "intercepts"]

  defp same_passed?(index, links, gone) do
    called =
      for %{type: "calls", to: to} <- gone,
          m = index.by_id[to],
          own?(m) and index.functions[m.key].id == to,
          uniq: true,
          do: m

    called == [] or
      passed(called, Enum.filter(links, &(&1.type == "calls")), index.by_id, index.beans) ==
        Map.take(index.passed, Enum.map(called, & &1.key))
  end

  @doc false
  # The index without its elements, for `unpack/2`: small, and as small when
  # it is copied. What only the steps before that ask for is left out.
  @spec pack(t()) :: map()
  def pack(index) do
    index
    |> Map.drop([:by_id, :classes, :functions, :called, :fields, :dispatching, :handing])
    |> Map.update!(:implementations, fn all ->
      Map.new(all, fn {id, methods} -> {id, Enum.map(methods, & &1.id)} end)
    end)
  end

  @doc false
  @spec unpack(map(), [Element.t()]) :: t()
  def unpack(packed, elements) do
    by_id = by_id(elements)

    packed
    |> Map.merge(%{
      by_id: by_id,
      classes: by_key(elements, "unit"),
      functions: by_key(elements, "function"),
      implementations: implementations_in(packed, by_id)
    })
    |> with_called()
  end

  @doc false
  @spec implementations_in(map(), %{String.t() => Element.t()}) :: %{String.t() => [Element.t()]}
  def implementations_in(packed, by_id),
    do: Map.new(packed.implementations, fn {id, ids} -> {id, Enum.map(ids, &by_id[&1])} end)

  defp by_id(elements), do: Map.new(elements, &{&1.id, &1})

  defp by_key(elements, type),
    do: for(%Element{type: ^type} = e <- elements, into: %{}, do: {e.key, e})

  defp with_called(index) do
    called =
      Map.new(index.implementations, fn {id, methods} -> {id, called_as(index, methods)} end)

    fields =
      for {key, %{attributes: %{"fields" => fields}}} <- index.classes,
          length(fields) > @few_fields,
          into: %{},
          do:
            {key,
             fields |> Enum.filter(&is_map/1) |> Enum.reverse() |> Map.new(&{&1["name"], &1})}

    Map.merge(index, %{called: called, fields: fields})
  end

  defp called_as(index, implementations) do
    {lambdas, methods} = Enum.split_with(implementations, &lambda?/1)

    %{
      lambdas: lambdas,
      keys: MapSet.new(lambdas, & &1.key),
      owners:
        for(m <- methods, code?(m) or made?(index, m), into: %{}, do: {owner_key(index, m), m}),
      one?: match?([_], implementations) and lambdas == []
    }
  end

  defp called_of(index, target),
    do: index.called[target.id] || called_as(index, [target])

  # The index with the targets of every place that makes a dispatched call.
  # Places that ask the same (such as all calls of an interface on an object
  # that the map does not place) get one list, built once.
  defp placed(index, shared?) do
    # Questions are about one called method: those of two have no group in common.
    calls =
      for {id, _} <- index.dispatching,
          caller = index.by_id[id],
          %{"kind" => "call", "dispatch" => true, "method" => key} = node <-
            flow_nodes(caller.attributes),
          is_map_key(index.functions, key),
          do: {key, caller, node}

    calls =
      calls |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0)) |> Enum.sort_by(&elem(&1, 0))

    found = groups(calls, index, shared?)

    {places, groups, _} =
      for {{key, calls}, {numbers, groups}} <- Enum.zip(calls, found),
          reduce: {%{}, %{0 => []}, 0} do
        {places, all, before} ->
          %{id: id} = index.functions[key]
          number = &if(&1 == 0, do: 0, else: &1 + before)

          {for({{caller, node}, n} <- Enum.zip(calls, numbers), into: places) do
             {{caller.id, id, node}, number.(n)}
           end, for({n, targets} <- groups, n > 0, into: all, do: {number.(n), targets}),
           before + map_size(groups) - 1}
      end

    %{index | places: places, groups: groups}
  end

  # For each called method the number of the group of each of its calls, and the groups.
  defp groups(calls, index, true) do
    Parallel.with_workers(index, fn map ->
      calls
      |> Parallel.chunks()
      |> map.(fn chunk, index -> Enum.map(chunk, &groups_of(&1, index)) end)
      |> Enum.concat()
    end)
  end

  defp groups(calls, index, false), do: Enum.map(calls, &groups_of(&1, index))

  defp groups_of({key, calls}, index) do
    target = index.functions[key]

    {numbers, found} =
      Enum.map_reduce(calls, nothing_found(), fn {caller, node}, found ->
        settle(index, target, node, caller, nil, found)
      end)

    {numbers, found.groups}
  end

  # The groups of targets found so far, by number and by what was asked.
  defp nothing_found, do: %{groups: %{0 => []}, numbers: %{}}

  # The group for a question, from `fun` where it is new.
  defp group(found, question, fun) do
    case found.numbers do
      %{^question => group} ->
        {group, found}

      numbers ->
        targets = for {class, m} <- fun.(), do: {class && class.key, m.id}
        group = if targets == [], do: 0, else: map_size(found.groups)

        {group,
         %{
           found
           | numbers: Map.put(numbers, question, group),
             groups: Map.put(found.groups, group, targets)
         }}
    end
  end

  # What the code writes to each field: the key of the method, and the value.
  defp written(functions) do
    for %{key: key, attributes: a} <- functions,
        %{"kind" => "write", "class" => class, "field" => name} = n <- flow_nodes(a) do
      {{class, name}, {key, n["value"]}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The calls of each private method and constructor that has parameters:
  # the key of the caller and the position of the node in its flow; none
  # unless each caller (`calls` links) shows its calls there and hands over
  # the arguments itself.
  defp passed(functions, links, by_id, beans) do
    own = for m <- functions, not bean?(m, beans), into: %{}, do: {m.id, m.key}

    callers =
      for %{from: from, to: to} when is_map_key(own, to) <- links, reduce: %{} do
        acc -> Map.update(acc, to, [from], &[from | &1])
      end

    for {id, from} <- callers,
        length(from) <= @max_callers,
        key = own[id],
        found = Enum.map(from, &calls_of(by_id[&1], key)),
        [] not in found,
        found = Enum.concat(found),
        not Enum.any?(found, &match?({_, :reference}, &1)),
        into: %{},
        do: {key, found}
  end

  defp calls_of(%Element{key: caller, attributes: a}, key) do
    for {%{"method" => ^key} = n, i} <- Enum.with_index(flow_nodes(a)),
        do: {caller, if(is_map_key(n, "lambda"), do: :reference, else: i)}
  end

  defp calls_of(nil, _key), do: []

  # Whether only code calls the method, and never one that overrides it,
  # unless it makes a bean (`bean?/2`).
  defp own?(%Element{key: key, attributes: a}) do
    (a["kind"] == "constructor" or "private" in (a["access"] || [])) and
      a["annotations"] in [nil, []] and not String.contains?(key, "()")
  end

  defp bean?(%Element{parent: class, attributes: a}, beans),
    do: a["kind"] == "constructor" and MapSet.member?(beans, class)

  # The outermost classes with a method whose flow is not whole.
  defp cut(functions) do
    for %Element{key: key} <- functions,
        into: MapSet.new(),
        do: key |> String.split("#") |> hd() |> outermost()
  end

  defp outermost(class), do: class |> String.split("$") |> hd()

  # Where each lambda body is created: the method first by key, and the
  # position of the lambda node in its flow.
  defp created(creating, functions) do
    for %Element{key: creator} = m <- Enum.sort_by(creating, & &1.key),
        {%{"kind" => "call", "lambda" => true, "method" => key}, i} <-
          Enum.with_index(flow_nodes(m.attributes)),
        is_map_key(functions, key) and lambda?(functions[key]),
        reduce: %{} do
      acc -> Map.put_new(acc, key, {creator, i})
    end
  end

  @doc """
  The targets of a dispatched call `node` of method `target`, made in the
  control flow of `caller`, for an object of class `this` if given (see
  the module documentation); empty if the map knows none.
  """
  @spec targets(t(), Element.t(), map(), Element.t() | nil, Element.t() | nil) :: [target()]
  def targets(index, %Element{} = target, node, caller, this \\ nil) do
    case this == nil and caller != nil and index.places[{caller.id, target.id, node}] do
      group when is_integer(group) ->
        elements(index, index.groups[group])

      _ ->
        {group, found} = settle(index, target, node, caller, this, nothing_found())
        elements(index, found.groups[group])
    end
  end

  defp elements(index, targets),
    do: for({class, id} <- targets, do: {class && index.classes[class], index.by_id[id]})

  defp settle(index, target, node, caller, this, found) do
    called = called_of(index, target)

    case this_class(index, node, caller, this) do
      nil -> by_receiver(index, {target, called}, node, caller, this, found)
      key -> all(index, {target, %{called | lambdas: []}}, node, key, {false, nil}, found)
    end
  end

  defp by_receiver(index, {target, _} = called, node, caller, this, found) do
    receiver = receiver(index, target, node)
    class = this_class(index, %{"this" => true}, caller, this)

    with {0, found} <- made_targets(index, called, node, caller, found),
         do: by_origin(index, called, node, caller, {class, receiver}, found)
  end

  defp receiver(index, target, node), do: node["receiver"] || owner_key(index, target)

  defp by_origin(index, {_, methods} = called, node, caller, {class, receiver}, found) do
    {refs, points} = origins_at(index, methods, node, caller, {class, receiver})
    field = origin_field(index, refs, {class, caller}, receiver)
    args = field && type_arguments(field, receiver)
    all = &all(index, called, node, receiver, {&1, args}, &2)

    with {0, found} <- narrowed(index, called, points, {caller, field, receiver}, all, found),
         {0, found} <- local(called, node, caller, {refs, field}, found) do
      all.(false, found)
    end
  end

  # Where the object of the call comes from, and the beans there.
  defp origins_at(index, %{lambdas: lambdas}, node, caller, {class, receiver}) do
    refs = origins(index, node, caller, class, receiver, lambdas)
    {refs, for(ref <- List.wrap(refs), ref != :unknown, do: point(index, class, ref))}
  end

  # Whether a class is the receiver, or one above or below it.
  defp related?(index, class, receiver),
    do: class in ancestors(index, receiver) or receiver in reached_from(index.parents, class)

  # The targets for the classes and lambdas that the object of the call can
  # be, where the map shows each place that makes it and knows what each
  # runs; else none.
  defp made_targets(_index, _called, _node, nil, found), do: {0, found}
  # One method with code runs whatever the object is.
  defp made_targets(_index, {_, %{one?: true}}, _node, _caller, found), do: {0, found}

  defp made_targets(index, called, node, caller, found) do
    {caller, value} = object(index, node, caller)

    with [_ | _] = keys <- made_anywhere(index, caller, value),
         keys = Enum.uniq(keys),
         {group, found} = exactly(index, called, keys, found),
         true <- length(found.groups[group]) == length(keys) do
      {group, found}
    else
      _ -> {0, found}
    end
  end

  defp origin_field(index, [{"field", name}], {class, _caller}, receiver),
    do: declared(index, class, name, receiver)

  defp origin_field(index, :unknown, {_class, caller}, receiver),
    do: creation_field(index, caller, receiver)

  defp origin_field(_index, _refs, _where, _receiver), do: nil

  # The targets where the injection points or the injected field narrow
  # the call; none where they do not or where nothing would be left.
  defp narrowed(index, called, points, {caller, field, receiver}, all, found) do
    cond do
      named?(points) ->
        exactly(index, called, Enum.concat(points), found)

      :unknown not in points and field != nil and injected?(index, caller, field, receiver) ->
        all.(true, found)

      true ->
        {0, found}
    end
  end

  defp named?(points), do: points != [] and Enum.all?(points, &is_list/1)

  # The lambdas made in the calling method, where nothing says where the
  # object comes from.
  defp local({target, called}, node, caller, {:unknown, nil}, found) do
    lambdas = called.lambdas |> local_lambdas(node, caller) |> Enum.sort_by(& &1.key)

    group(found, {:local, target.id, Enum.map(lambdas, & &1.key)}, fn ->
      for m <- lambdas, do: {nil, m}
    end)
  end

  defp local(_called, _node, _caller, _origin, found), do: {0, found}

  # The targets for the beans of an injection point.
  defp exactly(index, {target, called}, keys, found),
    do: group(found, {:exactly, target.id, keys}, fn -> exact_targets(index, called, keys) end)

  # For the key of a class the method it runs, for the key of a function
  # that implements the method (a lambda that is a bean) that function.
  defp exact_targets(index, called, keys) do
    for key <- Enum.uniq(keys),
        target <- [exact(index, key, called)],
        target != nil do
      target
    end
    |> Enum.sort_by(fn {c, m} -> {if(c, do: c.key, else: owner_key(index, m)), m.key} end)
  end

  defp exact(index, key, %{owners: owners, keys: lambdas}) do
    case index.classes[key] do
      %Element{} ->
        index |> with_together([key]) |> Enum.map(&run(index, &1, owners)) |> first()

      nil ->
        if MapSet.member?(lambdas, key),
          do: {nil, index.functions[key]},
          else: named(index, key, owners)
    end
  end

  # A method that a reference to it puts in place of the called one.
  defp named(index, key, owners) do
    with %Element{} = m <- index.functions[key],
         class = owner_key(index, m),
         %{^class => ^m} <- owners,
         do: {index.classes[class], m},
         else: (_ -> nil)
  end

  # Of what the classes of one bean run, its own code comes before a method
  # that the framework provides.
  defp first(targets) do
    targets = Enum.filter(targets, & &1)
    Enum.find(targets, List.first(targets), fn {_class, m} -> code?(m) end)
  end

  # A class with the method among `owners` that its objects run, if any.
  defp run(index, key, owners) do
    with %Element{} = m <- nearest(index, key, owners), do: {index.classes[key], m}
  end

  @doc false
  # The method that the call of `target` runs for each of `keys`, of classes
  # and lambdas; none unless every one of them runs one.
  @spec run_for(t(), Element.t(), [String.t()]) :: [{String.t(), Element.t()}]
  def run_for(index, %Element{} = target, keys) do
    called = called_of(index, target)
    found = for key <- keys, {_class, m} <- [exact(index, key, called)], do: {key, m}
    if length(found) == length(keys), do: found, else: []
  end

  @doc false
  # The methods with a call on a field of `this` for which a class below theirs has an injection
  # point of its own, by id: what the call runs depends on the class of the object.
  @spec filled_below(t()) :: [String.t()]
  def filled_below(index) do
    filled =
      for {{id, "field", name}, _beans} <- index.points,
          %{key: class} <- [index.by_id[id]],
          above <- ancestors(index, class),
          above != class,
          into: MapSet.new(),
          do: {above, name}

    for {id, _} <- index.dispatching,
        m = index.by_id[id],
        class = owner_key(index, m),
        Enum.any?(flow_nodes(m.attributes), &on_filled?(&1, class, filled)),
        do: id
  end

  defp on_filled?(
         %{"dispatch" => true, "on" => %{"field" => name, "of" => %{"this" => true}}},
         class,
         filled
       ),
       do: MapSet.member?(filled, {class, name})

  defp on_filled?(_node, _class, _filled), do: false

  @doc false
  # What the dispatched calls of a method run for an object of exactly the class with this key, by
  # the numbers of the nodes, where that is one method: of a call on the object itself, or on
  # what its class has in a field. Where the beans there have no code for it, that is the
  # called method. False where the class is not of the type that has the called method, so the
  # code does not get there with such an object.
  @spec run_by(t(), Element.t(), String.t()) :: %{non_neg_integer() => String.t() | false}
  def run_by(index, %Element{} = m, class) do
    for {%{"kind" => "call", "dispatch" => true, "method" => key} = node, i} <-
          m.attributes |> flow_nodes() |> Enum.with_index(),
        %Element{} = target <- [index.functions[key]],
        [id] <- [run_by(index, m, class, target, node)],
        into: %{},
        do: {i, id}
  end

  defp run_by(index, _m, class, target, %{"this" => true}) do
    case run_for(index, target, [class]) do
      [{_class, %{id: id}}] -> [id]
      [] -> if instance?(index, class, owner_key(index, target)) == false, do: [false], else: []
    end
  end

  defp run_by(
         index,
         m,
         class,
         target,
         %{"on" => %{"field" => _, "of" => %{"this" => true}}} = node
       ) do
    called = called_of(index, target)
    {_refs, points} = origins_at(index, called, node, m, {class, receiver(index, target, node)})
    beans = if named?(points), do: Enum.concat(points), else: []

    case exact_targets(index, called, beans) do
      [] ->
        if beans != [] and Enum.all?(beans, &is_map_key(index.classes, &1)),
          do: [target.id],
          else: []

      found ->
        found |> Enum.map(fn {_class, %{id: id}} -> id end) |> Enum.uniq()
    end
  end

  defp run_by(_index, _m, _class, _target, _node), do: []

  # The class of the object of a call on `this`: `this`, else the
  # caller's class.
  defp this_class(_index, %{"this" => true}, _caller, %Element{key: key}), do: key

  defp this_class(index, %{"this" => true}, %Element{} = caller, nil) do
    case index.by_id[caller.parent] do
      %Element{type: "unit", key: key} -> key
      _ -> nil
    end
  end

  defp this_class(_index, _node, _caller, _this), do: nil

  @doc """
  For each method with code whose control flow makes a dispatched call
  on `this`: the classes below its own that run it (inherit it) and for
  which such a call has other targets than for the method's own class,
  sorted by key. Outputs show what the method runs for an object of each.
  """
  @spec variants(t()) :: %{String.t() => [Element.t()]}
  def variants(index) do
    for {id, _} <- index.dispatching,
        m = index.by_id[id],
        calls = this_calls(m, index.functions),
        calls != [],
        classes = variant_classes(index, m, calls),
        classes != [],
        into: %{},
        do: {m.id, classes}
  end

  defp this_calls(m, methods) do
    for %{"kind" => "call", "dispatch" => true, "this" => true} = n <- flow_nodes(m.attributes),
        target = methods[n["method"]],
        target != nil,
        do: {target, n}
  end

  defp variant_classes(index, m, calls) do
    own = owner_key(index, m)
    %{owners: owners} = called_of(index, m)
    calls = for {target, n} <- calls, do: {target, n, targets(index, target, n, m)}

    for key <- index |> descendants(own) |> Enum.sort(),
        class = index.classes[key],
        instantiable?(class),
        nearest(index, key, owners) == m,
        Enum.any?(calls, fn {target, n, own} ->
          targets(index, target, n, m, class) != own
        end),
        do: class
  end

  # The targets for an object of the receiver or of a class below it.
  defp all(index, {target, called}, node, receiver, {beans?, args}, found) do
    lambdas = if beans? or node["receiver"] != nil, do: [], else: called.lambdas

    group(found, {:all, target.id, receiver, lambdas != [], beans?, args}, fn ->
      classes =
        for key <- with_together(index, [receiver | descendants(index, receiver)]),
            class = index.classes[key],
            possible?(index, class, beans?, receiver, args),
            m = nearest(index, class.key, called.owners),
            m != nil,
            code?(m) or match?({_class, ^m}, exact(index, key, called)),
            do: {class, m}

      Enum.sort_by(classes ++ for(m <- lambdas, do: {nil, m}), fn {c, m} ->
        {if(c, do: c.key, else: owner_key(index, m)), m.key}
      end)
    end)
  end

  # The classes and those that their beans represent or run besides them,
  # each once.
  defp with_together(index, keys),
    do: Enum.uniq(keys ++ Enum.flat_map(keys, &Map.get(index.together, &1, [])))

  # ---- Calls of a method ----

  @doc """
  The methods that each dispatched call of a method may reach, by the ids
  of the calling and the called method (the `from` and `to` of the
  `calls` link, which stands for every place where the one calls the
  other): the ids of the methods that `targets/5` gives for these places
  together, sorted. What follows calls without drawing the code (queries,
  the effects behind a call) takes the methods from here, so that it
  reaches what the drawn code shows.

  A call is left out where that cannot be told: the caller has no control
  flow in the map or a truncated one, none of its nodes makes the call,
  or a place has no target.
  """
  @spec reached(t(), [Element.t()]) :: %{{String.t(), String.t()} => [String.t()]}
  def reached(index, elements) do
    calls =
      for %Element{id: id, attributes: %{"control_flow" => flow}} = caller <- elements,
          is_map_key(index.dispatching, id),
          flow["truncated"] != true,
          {to, groups} <- places(index, caller, ControlFlow.nodes(flow)),
          0 not in groups,
          do: {{caller.id, to}, groups |> Enum.uniq() |> Enum.sort()}

    ids =
      for groups <- calls |> Enum.map(&elem(&1, 1)) |> Enum.uniq(), into: %{} do
        targets = Enum.flat_map(groups, &index.groups[&1])
        {groups, targets |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()}
      end

    Map.new(calls, fn {call, groups} -> {call, ids[groups]} end)
  end

  # The groups of targets of the places where the caller makes a dispatched
  # call, by the id of the called method.
  defp places(index, caller, nodes) do
    for %{"kind" => "call", "dispatch" => true, "method" => key} = node <- nodes,
        %Element{} = target <- [index.functions[key]] do
      {target.id, index.places[{caller.id, target.id, node}]}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The methods that the dispatched calls on `this` of a method reach for
  sure, by the ids of the calling and the called method, sorted. Where
  each `exposes`, `listens` and `handles` link of a method names the
  `beans` it is called on and no `calls` link leads to the method
  (directly, or dispatched to a method it overrides or implements), it
  runs once on an object of each class that all these links name. A call
  on `this` then runs the method of each of them, though one object runs
  one alone.

  None (`[]`) for a call of a method without code that reaches one other
  method alone, but at a place where the map does not know the object: it may be of
  a class that the map does not hold, such as one that a `ServiceLoader`
  finds or a caller outside the map passes. The map knows the object of a
  call on `this`, one whose injection point names its beans, and one that is
  made in sight.

  None either, but for an object made in sight, where a class that was not read (attribute
  `unread`) may run in place of the one method: in a call of a method of its super class or of an
  interface of it, or, if what it says of these was not read, of any interface. A
  class below one that the map has, in an artifact that it does not, is not known.
  `CallTargets.sure/3` reads both.
  """
  @spec certain(t(), [SdmapSdk.Link.t()]) :: %{{String.t(), String.t()} => [String.t()]}
  def certain(index, links), do: Map.merge(entered(index, links), unknown(index))

  defp unknown(index) do
    # Many places share a group.
    alone = for {group, targets} <- index.groups, one?(targets), into: MapSet.new(), do: group

    unread = Unread.below(Map.values(index.by_id), &Map.get(index.parents, &1, []))

    for {{from, to, node}, group} <- index.places,
        group in alone,
        target = index.by_id[to],
        below? <- [not code?(target) and not match?([{_, ^to} | _], index.groups[group])],
        unread? <- [unread?(unread, index.by_id[target.parent], below?)],
        below? or unread?,
        known = known(index, target, node, index.by_id[from]),
        known == :unknown or (unread? and known != :made),
        into: %{},
        do: {{from, to}, []}
  end

  # Whether a class that was not read may have a method in place of this one.
  defp unread?(nil, _class, _below?), do: false
  defp unread?(:any, class, below?), do: below? and class.attributes["kind"] == "interface"
  defp unread?(types, class, _below?), do: class.key in types

  defp one?([]), do: false
  defp one?([{_class, id} | rest]), do: Enum.all?(rest, &(elem(&1, 1) == id))

  # Whether the map knows each class that the object of a call can be of,
  # and what the call runs for it: `:made` if it is made in sight.
  defp known(_index, _target, %{"this" => true}, _caller), do: :known

  defp known(index, target, node, caller) do
    class = this_class(index, %{"this" => true}, caller, nil)
    at = {class, receiver(index, target, node)}
    {_refs, points} = origins_at(index, called_of(index, target), node, caller, at)

    {keys, known} =
      if named?(points) do
        {Enum.concat(points), :known}
      else
        {caller, value} = object(index, node, caller)
        {made_anywhere(index, caller, value), :made}
      end

    if is_list(keys) and run_for(index, target, Enum.uniq(keys)) != [],
      do: known,
      else: :unknown
  end

  defp entered(index, links) do
    entered =
      links
      |> Enum.filter(&(&1.type in @entries and is_map_key(index.dispatching, &1.from)))
      |> Enum.group_by(& &1.from, & &1.attributes["beans"])
      |> Enum.filter(fn {_id, lists} -> Enum.all?(lists, &is_list/1) end)

    called = if entered == [], do: nil, else: called(index, links)

    for {id, [first | rest]} <- entered,
        not MapSet.member?(called, id),
        %Element{} = caller <- [index.by_id[id]],
        beans = Enum.filter(first, fn key -> Enum.all?(rest, &(key in &1)) end),
        {target, _node} <- this_calls(caller, index.functions),
        called = %{called_of(index, target) | keys: MapSet.new()},
        [_ | _] = found <- [exact_targets(index, called, beans)],
        into: %{} do
      {{id, target.id}, found |> Enum.map(&elem(&1, 1).id) |> Enum.uniq() |> Enum.sort()}
    end
  end

  # The ids of the methods that a `calls` link leads to, with those that
  # a dispatched one may run instead.
  defp called(index, links) do
    for %{type: "calls", to: to, attributes: a} <- links,
        below = if(a["dispatch"] == true, do: Map.get(index.implementations, to, []), else: []),
        id <- [to | Enum.map(below, & &1.id)],
        into: MapSet.new(),
        do: id
  end

  @doc """
  The ids of the methods to follow for a `calls` link: a call that is not
  dispatched reaches the called method alone. A dispatched one reaches
  the called method and those that override or implement it, directly or
  further down (`below`, asked only for such a call). Where `reached/2` has the methods that its
  places reach (`ids`, nil for none), these take the place of the methods
  that count (`counts?/3`, asked for the id of a method). A method that
  does not stays: it stands for classes that the map does not hold, which
  `reached/2` cannot rule out, and what the map says about it holds
  whichever class runs.
  """
  @spec followed(
          SdmapSdk.Link.t(),
          [String.t()] | nil,
          (-> [String.t()]),
          (String.t() -> boolean())
        ) :: [String.t()]
  def followed(%SdmapSdk.Link{attributes: %{"dispatch" => true}, to: to}, nil, below, _counts?),
    do: [to | below.()]

  def followed(%SdmapSdk.Link{attributes: %{"dispatch" => true}, to: to}, ids, below, counts?),
    do: Enum.uniq(ids ++ Enum.reject([to | below.()], counts?))

  def followed(%SdmapSdk.Link{to: to}, _ids, _below, _counts?), do: [to]

  @doc """
  Whether a method that `followed/4` gives is one of several that the call
  may run: any but the called one, and that too where `reached/2` has others
  besides it.
  """
  @spec one_of?(String.t(), SdmapSdk.Link.t(), [String.t()] | nil) :: boolean()
  def one_of?(to, %SdmapSdk.Link{to: to}, [_, _ | _] = ids), do: to in ids
  def one_of?(id, %SdmapSdk.Link{to: to}, _ids), do: id != to

  @doc """
  Of the `methods` that a call of the method `to` may run, the ids of those without code
  of which a caller uses one, where there are several: the methods that a framework
  provides (`counts?/3`), such as `save` of each repository that a generic service
  may hold. What the one does stands at that caller. So a chain that comes to the
  call from another method may run each of these, but goes on from none of them.
  """
  @spec chosen([Element.t() | nil], String.t()) :: [String.t()]
  def chosen([_, _ | _] = methods, to),
    do: for(%Element{id: id} = m <- methods, id != to and abstract?(m), do: id)

  def chosen(_methods, _to), do: []

  @doc """
  `followed/4` for a reader that has the elements by id and the
  `implementations/2`, all of which count, and that unites what a method
  leads to for all its callers: without those that a caller has `chosen/2`.
  """
  @spec followed_in(
          SdmapSdk.Link.t(),
          [String.t()] | nil,
          %{String.t() => [Element.t()]},
          %{String.t() => Element.t()}
        ) :: [String.t()]
  def followed_in(%SdmapSdk.Link{to: to} = link, ids, implementations, by_id) do
    methods = Map.get(implementations, to, [])

    ids = ids && ids -- chosen(Enum.map(ids, &by_id[&1]), to)

    if ids == nil,
      do: followed(link, nil, fn -> Enum.map(methods, & &1.id) end, & &1),
      else: followed(link, ids, fn -> [] end, &(counts?(by_id[&1]) or first?(&1, methods)))
  end

  defp first?(id, methods), do: match?([%{id: ^id} | _], methods)

  # ---- Implementations ----

  @doc """
  For each method that other methods override: the methods with code that
  a call of it marked `dispatch: true` may reach, by the method's id: the
  method itself if it has code, then every method with code that
  overrides or implements it, directly or further down, by key and id.
  A method of an interface that a component represents counts like one with
  code (`counts?/3`).

  A bridge method (`access` has `bridge`, such as the `handle(Object)`
  that javac adds to a class implementing `Handler<String>`) stands for
  the method of its class that it calls: it is replaced by that method,
  if it has code, and every method with code that overrides or implements
  it, directly or further down. A bridge that calls no method of its class, or several,
  which javac never produces, stays.
  """
  @spec implementations([Element.t()], [SdmapSdk.Link.t()]) ::
          %{String.t() => [Element.t()]}
  def implementations(elements, links),
    do: implementations(read(elements), by_type(links), by_id(elements))

  defp implementations(read, links, by_id) do
    overriders =
      for l <- links.above,
          Map.has_key?(by_id, l.from) and Map.has_key?(by_id, l.to),
          reduce: %{} do
        acc -> Map.update(acc, l.to, [l.from], &[l.from | &1])
      end

    made = made(links.represents, by_id)
    counts? = &(not abstract?(&1) or MapSet.member?(made, &1.parent))
    delegates = delegates(links.calls, Map.new(read.bridges, &{&1.id, &1}), by_id)

    for {id, _} <- overriders, into: %{} do
      called = by_id[id]

      others =
        id
        |> overriding(overriders, %{id => true})
        |> Map.delete(id)
        |> Map.keys()
        |> Enum.map(&by_id[&1])
        |> Enum.filter(counts?)
        |> Enum.sort_by(&{&1.key, &1.id})

      first = if counts?.(called), do: [called], else: []

      methods =
        (first ++ others)
        |> Enum.flat_map(&unbridge(&1, delegates, overriders, by_id))
        |> Enum.uniq_by(& &1.id)

      {id, methods}
    end
  end

  @doc """
  The ids of the interfaces that a component represents, from the
  `represents` links: a framework makes the object, so that each counts as
  a class, and its methods as methods with code (`counts?/3`).
  """
  @spec made([SdmapSdk.Link.t()], %{String.t() => Element.t()}) :: MapSet.t(String.t())
  def made(represents, by_id) do
    for %{from: from, to: to} <- represents,
        provided?(by_id[to], by_id[from]),
        into: MapSet.new(),
        do: to
  end

  defp provided?(%Element{type: "unit", attributes: a}, %Element{type: "component"}),
    do: a["kind"] == "interface"

  defp provided?(_unit, _component), do: false

  @doc """
  Whether a method counts as one that a dispatched call may run: it has
  code, or it is one of an interface that a component represents
  (`components` are those of its unit). Any other method without code
  stands for classes outside the map.
  """
  @spec counts?(Element.t() | nil, Element.t() | nil, [Element.t() | nil]) :: boolean()
  def counts?(method, unit \\ nil, components \\ [])
  def counts?(%Element{attributes: %{"control_flow" => %{}}}, _unit, _components), do: true
  def counts?(_method, unit, components), do: Enum.any?(components, &provided?(unit, &1))

  # The method of its own class that each bridge method calls, by the
  # bridge's id, where there is exactly one.
  defp delegates(links, bridges, by_id) do
    for %{from: id} = l when is_map_key(bridges, id) <- links,
        from = bridges[id],
        to = by_id[l.to],
        to != nil,
        to.type == "function" and to.parent == from.parent and not bridge?(to),
        reduce: %{} do
      acc -> Map.update(acc, from.id, [to], &[to | &1])
    end
    |> Enum.flat_map(fn
      {id, [to]} -> [{id, to}]
      _several -> []
    end)
    |> Map.new()
  end

  # A bridge as the method it calls, if it has code, and the methods with
  # code that override that one, sorted; any other method as itself.
  defp unbridge(method, delegates, overriders, by_id) do
    case delegates[method.id] do
      nil ->
        [method]

      to ->
        others =
          to.id
          |> overriding(overriders, %{to.id => true})
          |> Map.delete(to.id)
          |> Map.keys()
          |> Enum.map(&by_id[&1])
          |> Enum.reject(&abstract?/1)
          |> Enum.sort_by(&{&1.key, &1.id})

        if abstract?(to), do: others, else: [to | others]
    end
  end

  defp bridge?(element), do: "bridge" in Map.get(element.attributes, "access", [])

  defp overriding(id, overriders, seen) do
    overriders
    |> Map.get(id, [])
    |> Enum.reduce(seen, fn from, seen ->
      if Map.has_key?(seen, from),
        do: seen,
        else: overriding(from, overriders, Map.put(seen, from, true))
    end)
  end

  # A method without code in the map: abstract, or inherited from a
  # library type (attribute `inherited`), whose code is not in the map.
  defp abstract?(element),
    do:
      "abstract" in Map.get(element.attributes, "access", []) or
        Map.has_key?(element.attributes, "inherited")

  @doc """
  The name of a class as code outside it writes it: its own name after
  those of the classes it is nested in, such as `Outer.Inner`, or `Op.ADD`
  for the class body of an enum constant.
  """
  @spec class_name(t(), Element.t()) :: String.t()
  def class_name(index, %Element{} = class), do: class_name(index, class, 0)

  defp class_name(index, class, depth) do
    case index.by_id[class.parent] do
      # A class of a file is not called after it.
      %Element{type: "unit", attributes: %{"kind" => "module"}} ->
        class.name

      %Element{type: "unit"} = outer when depth < 32 ->
        class_name(index, outer, depth + 1) <> "." <> class.name

      _ ->
        class.name
    end
  end

  # ---- Classes ----

  # The classes directly below each class, sorted.
  defp children(classes, by_id, links) do
    declared = for {key, class} <- classes, super <- supers(class), do: {super, key}

    # A method that implements or overrides another one makes its class a
    # subtype of the other's, also where the class does not name it.
    linked =
      for l <- links,
          sub = class_of(by_id, by_id[l.from]),
          super = class_of(by_id, by_id[l.to]),
          sub != nil and super != nil and sub != super,
          do: {super, sub}

    for {super, sub} <- Enum.sort(Enum.uniq(declared ++ linked), :desc),
        Map.has_key?(classes, super) and Map.has_key?(classes, sub),
        reduce: %{} do
      acc -> Map.update(acc, super, [sub], &[sub | &1])
    end
  end

  defp class_of(by_id, %Element{type: "function", parent: parent}) do
    case by_id[parent] do
      %Element{type: "unit", key: key} -> key
      _ -> nil
    end
  end

  defp class_of(_by_id, _element), do: nil

  defp supers(%Element{attributes: a}) do
    [Map.get(a, "super") | Map.get(a, "interfaces", [])]
    |> Enum.filter(&is_binary/1)
  end

  # The classes below a class, transitively, in the order found.
  defp descendants(index, key), do: reached_from(index.children, key)

  defp reached_from(next, key), do: reached_from(next, [key], MapSet.new([key]), [])

  defp reached_from(_next, [], _seen, levels), do: levels |> Enum.reverse() |> Enum.concat()

  # Level by level: `keys` are the classes of one, those next to them the next.
  defp reached_from(next, keys, seen, levels) do
    {new, seen} =
      for key <- keys, class <- Map.get(next, key, []), reduce: {[], seen} do
        {new, seen} ->
          if MapSet.member?(seen, class),
            do: {new, seen},
            else: {[class | new], MapSet.put(seen, class)}
      end

    new = Enum.reverse(new)
    reached_from(next, new, seen, if(new == [], do: levels, else: [new | levels]))
  end

  # Whether the object may be of the class: one that may have objects,
  # a bean if the field holds beans, with the field's type arguments.
  defp possible?(_index, nil, _beans?, _receiver, _args), do: false

  defp possible?(index, class, beans?, receiver, args) do
    (instantiable?(class) or MapSet.member?(index.made, class.id)) and
      (not beans? or MapSet.member?(index.beans, class.id)) and
      (args == nil or arguments_match?(index, class, receiver, args))
  end

  # Whether the code may make objects of the class: no interface, annotation
  # or abstract class.
  defp instantiable?(%Element{attributes: a}) do
    Map.get(a, "kind", "class") in ["class", "enum", "record"] and
      "abstract" not in Map.get(a, "access", [])
  end

  # The method among `owners` (by the key of their class) that objects of
  # the class run: the class's own, else that of the nearest class above
  # it, super classes before interfaces.
  defp nearest(index, key, owners), do: nearest(index, [key], owners, %{}, 0)

  defp nearest(_index, [], _owners, _seen, _depth), do: nil
  defp nearest(_index, _keys, _owners, _seen, depth) when depth > 64, do: nil

  defp nearest(index, [key | rest], owners, seen, depth) do
    cond do
      Map.has_key?(owners, key) ->
        owners[key]

      Map.has_key?(seen, key) ->
        nearest(index, rest, owners, seen, depth + 1)

      true ->
        ups =
          case index.classes[key],
            do: (
              nil -> []
              c -> supers(c)
            )

        nearest(index, rest ++ ups, owners, Map.put(seen, key, true), depth + 1)
    end
  end

  # ---- The call's field ----

  # The lambdas among `lambdas` that the caller creates itself (a lambda
  # node in its flow), where the call is not made on a field or a known
  # receiver: the object is one of them.
  defp local_lambdas([], _node, _caller), do: []
  defp local_lambdas(_lambdas, %{"receiver" => r}, _caller) when is_binary(r), do: []
  defp local_lambdas(_lambdas, _node, nil), do: []

  defp local_lambdas(lambdas, _node, %Element{attributes: a}) do
    created =
      for %{"kind" => "call", "lambda" => true, "method" => key} <- flow_nodes(a),
          into: MapSet.new(),
          do: key

    Enum.filter(lambdas, &MapSet.member?(created, &1.key))
  end

  defp flow_nodes(attributes) do
    case Map.get(attributes, "control_flow") do
      %{"nodes" => nodes} when is_list(nodes) -> nodes
      _ -> []
    end
  end

  # Where the object of the call comes from: fields (`{"field", name}`)
  # and methods (`{"method", key}`) of `this`, or `:unknown`.
  defp origins(_index, _node, nil, _class, _receiver, _lambdas), do: :unknown

  defp origins(index, node, %Element{} = caller, class, receiver, lambdas) do
    {caller, value} = object(index, node, caller)

    context = %{
      index: index,
      nodes: flow_nodes(caller.attributes),
      parameters: Map.get(caller.attributes, "parameters", []),
      plain: get_in(caller.attributes, ["control_flow", "plain_parameters"]) || [],
      class: class,
      receiver: receiver,
      lambdas?: lambdas != []
    }

    case origins(context, [value], 0) do
      [] -> :unknown
      refs -> if :unknown in refs, do: :unknown, else: Enum.uniq(refs)
    end
  end

  @doc false
  # The object of a call as a value, with the method in whose flow the
  # value lies: the call's `on`. Two objects come from elsewhere. A
  # reference to a method of the object that a call hands on (`Port::run`,
  # a lambda node without `on`) runs on what the call that gets the
  # reference is made on. In the body of a lambda, a parameter is a value
  # that the lambda captures, or else what the call that gets the lambda
  # gives it, in the method that creates the lambda.
  @spec object(t(), map(), Element.t()) :: {Element.t(), map() | nil}
  def object(index, node, caller) do
    nodes = flow_nodes(caller.attributes)

    case {node, index.created[caller.key]} do
      {%{"lambda" => true}, _} when not is_map_key(node, "on") ->
        {caller, given(nodes, Enum.find_index(nodes, &(&1 == node)), 0)}

      {%{"on" => %{"parameter" => p}}, {creator, i}} when is_integer(p) ->
        creator = index.functions[creator]
        nodes = flow_nodes(creator.attributes)
        this = if "static" in Map.get(caller.attributes, "access", []), do: 0, else: 1
        captured = nodes |> Enum.at(i) |> Map.get("from", []) |> Enum.drop(this)
        own = p - length(captured)
        {creator, if(own < 0, do: Enum.at(captured, p), else: given(nodes, i, own))}

      _ ->
        {caller, node["on"]}
    end
  end

  # What the lambda of node `i` gets as its parameter `n`: what the node
  # says, else, for the first, what the call that gets it is made on.
  defp given(nodes, i, n) do
    case Enum.at(nodes, i) do
      %{"receives" => values} -> Enum.at(values, n)
      _ when n == 0 -> Enum.find_value(nodes, &if(gets?(&1, i), do: &1["on"]))
      _ -> nil
    end
  end

  defp gets?(node, i), do: %{"node" => i} in List.wrap(node["from"])

  # The origins of values; none for a value that cannot hold the object. Many
  # ways through the code may lead to the same value, so each step takes each once.
  defp origins(_context, [], _depth), do: []
  defp origins(_context, _values, depth) when depth > 16, do: [:unknown]

  defp origins(context, values, depth) do
    {next, found} =
      values
      |> Enum.flat_map(&origin(context, &1))
      |> Enum.uniq()
      |> Enum.split_with(&match?({:value, _}, &1))

    found ++ origins(context, for({:value, value} <- next, do: value), depth + 1)
  end

  defp origin(_context, %{"constant" => _}), do: []
  defp origin(_context, %{"computed" => _}), do: []

  # A field that the class of the object hides is no injection point of it.
  defp origin(context, %{"field" => name, "in" => class}),
    do: typed(context, field(context.index, class, name, 0)["type"], [:unknown])

  defp origin(context, %{"field" => name, "of" => %{"this" => true}}),
    do: typed(context, field(context.index, context.class, name, 0)["type"], [{"field", name}])

  defp origin(context, %{"static" => static}) when is_binary(static) do
    with [class, name] <- String.split(static, "#", parts: 2),
         %{"type" => type} <- field(context.index, class, name, 64) do
      typed(context, type, [:unknown])
    else
      _ -> [:unknown]
    end
  end

  defp origin(_context, %{"one_of" => values}) when is_list(values),
    do: for(value <- values, do: {:value, value})

  defp origin(context, %{"parameter" => i}) when is_integer(i),
    do:
      if(i in context.plain,
        do: [],
        else: typed(context, Enum.at(context.parameters, i), [:unknown])
      )

  defp origin(context, %{"node" => i}) when is_integer(i) do
    case Enum.at(context.nodes, i) do
      %{"kind" => "call", "lambda" => true} ->
        if context.lambdas?, do: [:unknown], else: []

      %{"kind" => "call", "method" => key} = call when is_binary(key) ->
        returned(context, call, context.index.functions[key])

      _ ->
        [:unknown]
    end
  end

  defp origin(_context, _value), do: [:unknown]

  @doc false
  # The keys of the classes and lambdas whose objects a value in the flow of
  # `m` can be, by all code of the map, or `:unknown`.
  @spec made_anywhere(t(), Element.t(), map()) :: [String.t()] | :unknown
  def made_anywhere(index, m, value), do: index |> made(m, value, 0, %{}) |> elem(0)

  @doc false
  # The field, with the class that declares it as `in`, or nil.
  @spec field(t(), String.t(), String.t()) :: map() | nil
  def field(index, class, name), do: field(index, class, name, 0)

  # The keys of the classes and lambdas whose objects a value in the flow of
  # method `m` can be, or `:unknown` unless the map shows all of them.
  # `known` keeps what each value gave at each depth: many ways through the
  # code may lead to the same one.
  defp made(_index, _m, _value, depth, known) when depth > 16, do: {:unknown, known}

  defp made(index, m, value, depth, known) do
    question = {m && m.id, value, depth, index.growing}

    case known do
      %{^question => keys} ->
        {keys, known}

      _ ->
        {keys, known} = found(index, m, value, depth, known)
        {keys, Map.put(known, question, keys)}
    end
  end

  defp found(_index, _m, %{"constant" => _}, _depth, known), do: {[], known}

  defp found(index, _m, %{"class" => class}, _depth, known),
    do: {in_map(index, class), known}

  defp found(%{functions: functions} = index, _m, %{"at" => key, "value" => value}, depth, known)
       when is_map_key(functions, key) do
    m = functions[key]

    with %{"field" => name, "of" => %{"this" => true}} <- value,
         [_ | _] = beans <- point(index, value["in"] || owner_key(index, m), {"field", name}),
         do: {beans, known},
         else: (_ -> made(index, m, value, depth + 1, known))
  end

  defp found(index, m, %{"one_of" => values}, depth, known) when is_list(values),
    do: all_made(index, for(v <- values, do: {m, v}), depth, known)

  defp found(index, _m, %{"field" => name, "in" => class}, depth, known),
    do: made_in_field(index, class, name, depth, known)

  defp found(index, m, %{"field" => name, "of" => %{"this" => true}}, depth, known),
    do: made_in_field(index, owner_key(index, m), name, depth, known)

  # A field of another object, whose class the map shows.
  defp found(index, m, %{"field" => name, "of" => %{} = of}, depth, known) do
    case made(index, m, of, depth + 1, known) do
      {[class], known} -> made_in_field(index, class, name, depth, known)
      {_, known} -> {:unknown, known}
    end
  end

  defp found(index, _m, %{"static" => static}, _depth, known) when is_binary(static) do
    with [class, name] <- String.split(static, "#", parts: 2),
         %{} = field <- field(index, class, name, 64) do
      {known(index, field["objects"] || only_class(index, field["type"])), known}
    else
      _ -> {:unknown, known}
    end
  end

  defp found(index, m, %{"node" => i}, depth, known) when is_integer(i),
    do: made_by(index, m, Enum.at(flow_nodes(m.attributes), i), depth, known)

  # What the callers pass; a method that hands its own parameter on to
  # itself adds nothing. Each level counts as several, to bound them.
  defp found(index, m, %{"parameter" => i} = parameter, depth, known) when is_integer(i) do
    passed =
      for {key, n} <- index.passed[m.key] || [],
          caller = index.functions[key],
          node = Enum.at(flow_nodes(caller.attributes), n),
          # `nil` for one that the flow does not know, which has to stay.
          value <- [Enum.at(node["from"] || [], i)],
          {key, value} != {m.key, parameter},
          do: {caller, value}

    if passed == [], do: {:unknown, known}, else: all_made(index, passed, depth + 3, known)
  end

  defp found(_index, _m, _value, _depth, known), do: {:unknown, known}

  defp in_map(index, class),
    do: if(is_map_key(index.classes, class), do: [class], else: :unknown)

  defp all_made(index, values, depth, known) do
    Enum.reduce_while(values, {[], known}, fn {m, value}, {all, known} ->
      case made(index, m, value, depth + 1, known) do
        {:unknown, known} -> {:halt, {:unknown, known}}
        {keys, known} -> {:cont, {Enum.uniq(keys ++ all), known}}
      end
    end)
  end

  defp made_by(index, _m, %{"kind" => "create", "class" => class} = node, _depth, known)
       when not is_map_key(node, "objects"),
       do: {in_map(index, class), known}

  defp made_by(_index, _m, %{"kind" => "call", "lambda" => true, "method" => key}, _depth, known),
    do: {[key], known}

  defp made_by(index, m, %{"objects" => values}, depth, known),
    do: all_made(index, for(v <- values, do: {m, v}), depth, known)

  defp made_by(
         %{functions: functions} = index,
         m,
         %{"kind" => "call", "method" => key} = call,
         depth,
         known
       )
       when is_map_key(functions, key) do
    callee = functions[key]

    methods =
      if call["dispatch"] == true,
        do: growing(index, m, call["on"], callee) || any(index, callee),
        else: [{nil, callee}]

    if is_list(methods) and Enum.all?(methods, fn {_class, x} -> whole?(x) end),
      do: all_made(index, given_back(methods, m, call), depth, known),
      else: {:unknown, known}
  end

  defp made_by(_index, _m, _node, _depth, known), do: {:unknown, known}

  # What the methods return, each with the method to look at: a parameter is
  # what the call passes, `this` an object of the class that runs it.
  defp given_back(methods, m, call) do
    for {class, x} <- methods, %{"kind" => "return"} = n <- flow_nodes(x.attributes) do
      case n["value"] do
        %{"parameter" => i} -> {m, Enum.at(call["from"] || [], i)}
        %{"this" => true} when class != nil -> {x, %{"class" => class}}
        value -> {x, value}
      end
    end
  end

  # The methods that a dispatched call may run, for an object of any class.
  defp any(index, callee) do
    case Map.get(index.implementations, callee.id, [callee]) do
      [] -> :unknown
      methods -> for x <- methods, do: {nil, x}
    end
  end

  # Those of a call on the field whose classes are being collected (see
  # `grown/5`), each with the class that runs it; nil for another call.
  defp growing(index, m, %{"field" => name, "of" => %{"this" => true}} = on, callee) do
    field = field(index, on["in"] || owner_key(index, m), name, 0)

    case field && index.growing[{field["in"], name}] do
      nil -> nil
      [] -> []
      keys -> with [] <- run_for(index, callee, keys), do: :unknown
    end
  end

  defp growing(_index, _m, _on, _callee), do: nil

  defp whole?(%Element{attributes: a}),
    do: is_map(a["control_flow"]) and a["control_flow"]["truncated"] != true

  defp known(index, classes) do
    if classes != [] and Enum.all?(classes, &is_map_key(index.classes, &1)),
      do: classes,
      else: :unknown
  end

  # The class of any object of a type that has no classes below it; an
  # interface may have lambdas.
  defp only_class(index, type) do
    case index.classes[type] do
      %{attributes: %{"kind" => "interface"}} -> []
      %{} -> if index.children[type], do: [], else: [type]
      nil -> []
    end
  end

  # What the code writes to a field that nothing else writes, or what the
  # collection there holds.
  defp made_in_field(index, class, name, depth, known) do
    case field(index, class, name, 0) do
      %{"objects" => classes} -> {known(index, classes), known}
      _ -> made_written(index, class, name, depth, known)
    end
  end

  @doc false
  # The field, if its writes in the map are all there are: no framework
  # writes it, and the flow of each method that may is whole.
  @spec written_in_sight(t(), String.t(), String.t()) :: map() | nil
  def written_in_sight(index, class, name) do
    with %{"in" => owner, "annotations" => []} = field <- field(index, class, name),
         false <- is_map_key(field, "objects"),
         false <- Enum.any?(writers(index, owner, field["access"]), &(&1 in index.cut)) do
      field
    else
      _ -> nil
    end
  end

  # The outermost classes whose code may write a field of `class`.
  defp writers(index, class, access) do
    cond do
      "private" in access or "final" in access ->
        [outermost(class)]

      "public" in access ->
        index.cut

      true ->
        Enum.filter(index.cut, &(package(&1) == package(class))) ++ below(index, class, access)
    end
  end

  defp below(index, class, access),
    do: if("protected" in access, do: Enum.map(descendants(index, class), &outermost/1), else: [])

  defp package(class), do: String.replace(class, ~r/[^.]*$/, "")

  defp made_written(index, class, name, depth, known) do
    with %{"in" => class, "annotations" => [], "access" => access} <- field(index, class, name, 0),
         true <- "private" in access or "final" in access,
         false <- MapSet.member?(index.cut, outermost(class)),
         [_ | _] = values <- index.written[{class, name}] do
      values = for {key, value} <- values, do: {index.functions[key], value}
      grown(index, {class, name}, values, {[], %{}}, depth, known)
    else
      _ -> {:unknown, known}
    end
  end

  # What `values` put into a field that they may read themselves
  # (`state = state.next()`): first what they give without it, then what
  # they give for each class that came up (`new`), until none does.
  defp grown(%{growing: growing}, field, _values, _found, _depth, known)
       when is_map_key(growing, field),
       do: {growing[field], known}

  defp grown(index, field, values, {new, all}, depth, known) do
    all = for key <- new, into: all, do: {key, true}
    growing = %{index | growing: Map.put(index.growing, field, new)}

    case all_made(growing, values, depth, known) do
      {:unknown, known} ->
        {:unknown, known}

      {keys, known} ->
        case fresh(keys, all) do
          [] -> {Map.keys(all), known}
          new -> grown(index, field, values, {new, all}, depth, known)
        end
    end
  end

  defp fresh(keys, known), do: for(key <- keys, not is_map_key(known, key), uniq: true, do: key)

  # What a call gives. A plain value holds no object of the map. A method
  # outside the map gives what it is made on or is given. A call on `this` of a
  # getter gives its field, of another method the method (an injection
  # point such as a `@Lookup` method).
  defp returned(_context, %{"plain_result" => true}, _callee), do: []

  defp returned(context, %{"method" => key} = call, nil) do
    on = if Map.has_key?(call, "on"), do: [call["on"]], else: []
    values = for value <- on ++ (call["from"] || []), do: {:value, value}
    typed(context, return_type(key), values)
  end

  defp returned(context, call, %Element{key: key, attributes: a}) do
    case {call, a} do
      {%{"this" => true}, %{"property" => %{"access" => "read", "name" => name}}} ->
        [{"field", name}]

      {%{"this" => true}, _} ->
        [{"method", key}]

      _ ->
        typed(context, a["returns"], [:unknown])
    end
  end

  # `origins` if a value of the type may hold the object, else none: no
  # class of the map that is neither above nor below the receiver does.
  defp typed(context, type, origins) do
    type = type && erased(type)

    if Map.has_key?(context.index.classes, type) and
         not related?(context.index, type, context.receiver),
       do: [],
       else: origins
  end

  # The class a method returns, from the descriptor in its key; nil for
  # an array or no descriptor.
  defp return_type(key) do
    case key |> String.split(")") |> List.last() do
      "L" <> class -> class |> String.trim_trailing(";") |> String.replace("/", ".")
      _ -> nil
    end
  end

  @doc false
  # Whether an object of exactly the class is one of the type. Of a type of a library only what
  # the map has tells: nil where it does not. No library extends a class of the map.
  @spec instance?(t(), String.t(), String.t()) :: boolean() | nil
  def instance?(index, class, type) do
    cond do
      type in ancestors(index, class) -> true
      is_map_key(index.classes, type) and is_map_key(index.classes, class) -> false
      true -> nil
    end
  end

  @doc false
  # Whether an object of the type is one of exactly this class: it can have objects, and no class
  # below it.
  @spec only?(t(), String.t()) :: boolean()
  def only?(index, class),
    do: instantiable?(index.classes[class]) and Map.get(index.children, class, []) == []

  # The class and the classes above it.
  defp ancestors(index, key), do: ancestors(index, [key], MapSet.new([key]), 0)

  defp ancestors(_index, [], seen, _depth), do: MapSet.to_list(seen)
  defp ancestors(_index, _keys, seen, depth) when depth > 256, do: MapSet.to_list(seen)

  defp ancestors(index, [key | rest], seen, depth) do
    ups =
      case index.classes[key] do
        nil -> []
        class -> Enum.reject(supers(class), &MapSet.member?(seen, &1))
      end

    ancestors(index, rest ++ ups, Enum.into(ups, seen), depth + 1)
  end

  @doc false
  # The beans at an injection point of the object's class, or of the
  # classes below it that have the point: their keys, `:unknown` where
  # the point does not name them, `:none` without a point.
  @spec point(t(), String.t() | nil, {String.t(), String.t()}) ::
          [String.t()] | :unknown | :none
  def point(_index, nil, _ref), do: :none

  def point(index, class, {kind, name}) do
    own = fn key ->
      case index.classes[key] do
        %Element{id: id} -> Map.fetch(index.points, {id, kind, name})
        nil -> :error
      end
    end

    found =
      case own.(class) do
        {:ok, beans} -> [beans]
        :error -> for key <- descendants(index, class), {:ok, beans} <- [own.(key)], do: beans
      end

    cond do
      found == [] -> :none
      Enum.all?(found, &is_list/1) -> Enum.concat(found)
      true -> :unknown
    end
  end

  # The field `name` of a class or of its super classes, as recorded, with
  # the class that declares it (`in`).
  defp field(_index, _class, _name, depth) when depth > 64, do: nil

  defp field(index, class, name, depth) do
    case index.classes[class] do
      %Element{attributes: a} ->
        case own_field(index.fields[class], a, name) do
          nil -> field(index, a["super"], name, depth + 1)
          field -> Map.put(field, "in", class)
        end

      nil ->
        nil
    end
  end

  defp own_field(%{} = by_name, _attributes, name), do: by_name[name]

  defp own_field(nil, attributes, name),
    do: Enum.find(Map.get(attributes, "fields", []), &(is_map(&1) and &1["name"] == name))

  # The field as %{class:, type:, generic:} if the call can be made on
  # it: it is of the receiver type or has it as a type argument.
  defp declared(index, class, name, receiver) do
    with %{"type" => type} = f <- field(index, class, name, 0),
         generic = f["generic_type"] || type,
         true <- type == receiver or receiver in Enum.map(arguments(generic), &erased/1) do
      %{class: class, type: type, generic: generic}
    else
      _ -> nil
    end
  end

  # In a lambda's body, the field read on the line that creates the
  # lambda, before it: the nearest such read of a field of the receiver
  # type or with it as a type argument.
  defp creation_field(_index, nil, _receiver), do: nil

  defp creation_field(index, %Element{key: key}, receiver) do
    with {creator, i} <- index.created[key],
         nodes = flow_nodes(index.functions[creator].attributes),
         %{"line" => line} when is_integer(line) <- Enum.at(nodes, i) do
      nodes
      |> Enum.take(i)
      |> Enum.reverse()
      |> Enum.take_while(&(&1["line"] == line and &1["kind"] not in @boundaries))
      |> Enum.find_value(fn
        %{"kind" => "read", "class" => class, "field" => name} ->
          declared(index, class, name, receiver)

        _ ->
          nil
      end)
    else
      _ -> nil
    end
  end

  # Whether the caller's class gets the field's type, or the receiver,
  # injected.
  defp injected?(index, %Element{parent: parent}, field, receiver) do
    Enum.any?([field.type, receiver], fn key ->
      case index.classes[key] do
        %Element{id: id} -> MapSet.member?(index.injects, {parent, id})
        nil -> false
      end
    end)
  end

  # The type arguments the field gives the receiver, if it is of that
  # type with arguments; nil otherwise.
  defp type_arguments(%{type: type, generic: generic}, receiver) do
    case arguments(generic) do
      [_ | _] = args when type == receiver -> args
      _ -> nil
    end
  end

  # Whether the nearest generic super type of the class with the
  # receiver's name gives it the same type arguments (or ones that do not
  # tell: type variables, wildcards, or none known).
  defp arguments_match?(index, class, receiver, args) do
    case generic_super(index, class, receiver, 0) do
      nil ->
        true

      theirs ->
        theirs = arguments(theirs)

        length(theirs) != length(args) or
          Enum.zip(theirs, args) |> Enum.all?(fn {a, b} -> open?(a) or open?(b) or a == b end)
    end
  end

  defp generic_super(_index, _class, _receiver, depth) when depth > 64, do: nil

  defp generic_super(index, %Element{attributes: a} = class, receiver, depth) do
    generics = [Map.get(a, "generic_super") | Map.get(a, "generic_interfaces") || []]

    case Enum.find(generics, &(is_binary(&1) and erased(&1) == receiver)) do
      nil ->
        for(s <- supers(class), up = index.classes[s], up != nil, do: up)
        |> Enum.find_value(&generic_super(index, &1, receiver, depth + 1))

      found ->
        found
    end
  end

  # A type variable (a name without a package) or a wildcard.
  defp open?(type), do: String.starts_with?(type, "?") or not String.contains?(type, ".")

  # The top-level type arguments of "a.B<C, d.E<F>>": ["C", "d.E<F>"].
  defp arguments(type) do
    case String.split(type, "<", parts: 2) do
      [_base, rest] -> rest |> String.replace_suffix(">", "") |> split_top()
      _ -> []
    end
  end

  defp split_top(s) do
    {parts, current, _} =
      s
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn
        ",", {parts, current, 0} -> {[current | parts], "", 0}
        "<" = c, {parts, current, d} -> {parts, current <> c, d + 1}
        ">" = c, {parts, current, d} -> {parts, current <> c, d - 1}
        c, {parts, current, d} -> {parts, current <> c, d}
      end)

    Enum.reverse([current | parts]) |> Enum.map(&String.trim/1)
  end

  defp erased(type), do: type |> String.split("<", parts: 2) |> hd()

  # ---- Methods ----

  @doc false
  # The key of the class of a method.
  @spec owner_key(t(), Element.t()) :: String.t()
  def owner_key(index, %Element{parent: parent, key: key}) do
    case index.by_id[parent] do
      %Element{type: "unit", key: class} -> class
      _ -> key |> String.split("#", parts: 2) |> hd()
    end
  end

  defp made?(index, %Element{parent: unit}), do: MapSet.member?(index.made, unit)

  defp code?(%Element{attributes: a}),
    do: "abstract" not in Map.get(a, "access", []) and not Map.has_key?(a, "inherited")

  @doc false
  @spec lambda?(Element.t()) :: boolean()
  def lambda?(%Element{attributes: a}), do: "synthetic" in Map.get(a, "access", [])
end
