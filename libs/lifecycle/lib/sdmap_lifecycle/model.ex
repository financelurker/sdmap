# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Model do
  @moduledoc """
  What the evaluation reads of a map, indexed once: the fields of objects
  that a dataset stores, the accesses of each function and its calls.

  A field is known by the class that declares it. Followed are the fields
  that hold one of a list of values: those whose stored `values` the map
  has, those whose type is an enum in the map, those of a type whose
  constants some code asks for (`when`), and numbers and texts that stand for a status
  (`SdmapLifecycle.Coded`). Of a new object, the key and the
  version count too, as they tell whether to save it creates a record.
  """

  alias SdmapLifecycle.Coded
  alias SdmapReach.{CallTargets, Interceptions, Origins}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link, Parallel}

  @enforce_keys [
    :by_id,
    :fields,
    :holding,
    :columns,
    :stored_in,
    :followed,
    :followed_in,
    :stored,
    :same,
    :held,
    :written_on,
    :keys,
    :accesses,
    :losing,
    :parts,
    :callees,
    :steps,
    :index,
    :certain,
    :passing,
    :reading,
    :targets
  ]
  # `methods`: the method of each variant for what a call gives (`SdmapReach.Given`), by its id.
  defstruct @enforce_keys ++
              [answering: MapSet.new(), undone: %{}, undoing: %{}, losable: %{}, methods: %{}]

  @typedoc "A field: the class that declares it, and its name."
  @type field :: {String.t(), String.t()}

  @typedoc "An access of a function to a dataset: a `reads` or `writes` link."
  @type access :: %{
          dataset: String.t(),
          does: [does()],
          nodes: [non_neg_integer()],
          possible: boolean(),
          stored?: boolean(),
          losable?: boolean(),
          undone?: boolean()
        }

  @typedoc """
  What an access does to one object or record: any of `kinds`, or, if the map
  does not tell, none of them.
  """
  @type does :: %{
          kinds: [String.t()],
          object: map() | nil,
          where: [map()] | nil,
          possible: boolean(),
          if_unset: [String.t()] | nil,
          result?: boolean()
        }

  @typedoc "What the constants of each enum hold, by class, constant and field or getter."
  @type held :: %{String.t() => %{String.t() => %{String.t() => map()}}}

  @type t :: %__MODULE__{}

  @spec new(
          [Element.t()],
          [Link.t()],
          CallTargets.t(),
          %{String.t() => Element.t()},
          boolean()
        ) :: t()
  def new(elements, links, targets, by_id, shared? \\ false) do
    steps = fn -> CallTargets.steps(targets, links, by_id, Interceptions.places(by_id, links)) end
    steps = Parallel.async(steps, shared?)
    of = Enum.group_by(links, & &1.type)
    maps = for l <- of["maps"] || [], l.attributes["collection"] != true, do: l
    mapped = mapped(maps, by_id)
    listed = listed(elements)
    types = types(elements, mapped)

    # Whether a field holds one of a list of values.
    {listed, others} = Enum.split_with(mapped, &listed?(&1, types, listed))
    held = held(elements)
    callees = callees(Map.get(of, "calls", []), by_id)
    coded = Coded.names(elements, held, callees, uncertain(others))
    coded_fields = Enum.filter(others, &is_map_key(coded, elem(&1, 0)))

    followed =
      for {field, _, _, _, dataset} <- listed ++ coded_fields, uniq: true, do: {dataset, field}

    columns =
      for {field, _, _, e, dataset} <- mapped, into: %{}, do: {{dataset, field}, e["column"]}

    accesses = accesses(Map.get(of, "reads", []) ++ Map.get(of, "writes", []), by_id)
    losing = losing(accesses)
    intercepting = Map.get(of, "intercepts", []) ++ Map.get(of, "represents", [])

    fields = fields(mapped, followed)

    model = %__MODULE__{
      by_id: by_id,
      fields: fields,
      # The classes whose objects have one of them.
      holding: for({class, _name} <- Map.keys(fields), into: MapSet.new(), do: class),
      columns: columns,
      stored_in:
        for(
          {dataset, field} <- followed,
          column = columns[{dataset, field}],
          into: %{},
          do: {{dataset, column}, field}
        ),
      followed: Enum.group_by(Enum.sort(followed), &elem(&1, 0), &elem(&1, 1)),
      followed_in: Enum.group_by(Enum.sort(followed), &elem(&1, 1), &elem(&1, 0)),
      stored: Map.merge(stored(mapped), Map.new(coded, &coded/1)),
      same: same(followed, coded, columns),
      held: held,
      written_on: written_on(mapped),
      keys: marked(mapped),
      accesses: accesses,
      losing: losing,
      parts: parts(losing, mapped, elements),
      callees: callees,
      steps: steps |> Parallel.await() |> said_at_callers(by_id, accesses),
      index: Index.new(by_id, intercepting),
      certain: CallTargets.certain(targets),
      passing: CallTargets.passing(targets),
      reading: SdmapReach.unstored(Map.get(of, "calls", [])),
      targets: targets,
      undone:
        of |> Map.get("calls", []) |> Enum.filter(&SdmapReach.undone?/1) |> set(&{&1.from, &1.to}),
      losable:
        accesses
        |> Map.values()
        |> Enum.concat()
        |> Enum.filter(& &1.losable?)
        |> set(& &1.dataset)
    }

    %{model | undoing: undoing(elements, model)}
  end

  defp listed?({field, _class, _name, entry, _dataset}, types, listed),
    do: entry["values"] != nil or types[field] in listed

  # The fields that may hold a status or anything else, by their names.
  defp uncertain(mapped) do
    for {field, class, name, entry, _} <- mapped,
        entry["key"] != true and entry["version"] != true,
        key <- [{class, name}, field],
        into: %{},
        do: {key, field}
  end

  # By column, the other constants with the number or text of the first.
  defp same(followed, coded, columns) do
    for {dataset, field} <- followed,
        others = for({_, [first | [_ | _] = more]} <- coded[field] || %{}, do: {first, more}),
        others != [],
        into: %{},
        do: {{dataset, columns[{dataset, field}]}, Map.new(others)}
  end

  defp callees(calls, by_id) do
    for(%{to: to} = l <- calls, callee = by_id[to], do: {l.from, {callee.key, to}})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {from, of} -> {from, Map.new(of)} end)
  end

  defp held(elements) do
    for %{type: "unit", key: class, attributes: %{"fields" => fields}} <- elements,
        constants =
          for(%{"holds" => holds, "name" => name} <- fields, do: {"#{class}##{name}", holds}),
        constants != [],
        into: %{},
        do: {class, Map.new(constants)}
  end

  # A number or text of a constant counts as that. Such a field holds no other constants.
  defp coded({field, names}) do
    named =
      for {text, [first | _]} <- names,
          value <- [{:constant, text}, {:static, first}],
          into: %{plain: true},
          do: {value, first}

    {field, named}
  end

  @doc "The class of a constant."
  @spec class_of(String.t()) :: String.t()
  def class_of(constant), do: constant |> String.split("#", parts: 2) |> hd()

  defp set(list, key), do: Map.new(list, &{key.(&1), true})

  # The functions whose code, or what that calls, may undo what was written before, and
  # those of which the map does not have any.
  defp undoing(elements, model) do
    may = fn
      %{id: id, attributes: %{"control_flow" => %{"nodes" => nodes}}} ->
        Enum.any?(nodes, &(is_map_key(&1, "undoes") and model.callees[id][&1["method"]] == nil))

      %{id: id, attributes: attributes} ->
        not is_map_key(attributes, "inherited") and not is_map_key(model.accesses, id) and
          all(model, id) == []
    end

    callers = for {id, called} <- model.steps, to <- called, do: {to, id}
    of = for %{type: "function"} = e <- elements, may.(e), do: e.id
    Origins.leading(of, Enum.group_by(callers, &elem(&1, 0), &elem(&1, 1)))
  end

  @doc "Whether a node of a function may undo what was written before, such as by a rollback."
  @spec undoes?(t(), String.t(), map()) :: boolean()
  def undoes?(model, id, node) do
    callee = model.callees[id][node["method"]]

    is_map_key(model.undoing, callee) or
      (is_map_key(node, "undoes") and not code?(model.by_id[callee]))
  end

  @doc """
  The model with the functions that answer those outside the map (`answering`): of the
  `entries` those that no code of the map calls, for which what they return is a value.
  """
  @spec answering(t(), [String.t()]) :: t()
  def answering(model, entries) do
    called =
      for {_id, steps} <- model.steps, step <- steps, into: MapSet.new() do
        case step do
          {:outer, id, _gate} -> id
          id -> id
        end
      end

    %{model | answering: MapSet.difference(MapSet.new(entries), called)}
  end

  defp said_at_callers(steps, by_id, accesses) do
    for {key, _to} = step <- steps,
        not match?({:start, _id}, key),
        into: %{},
        do: said_at_caller(step, by_id, accesses)
  end

  # What a call of a method shared by several interfaces does through one of
  # them (the `save` of all repositories) stands at the caller, with the
  # object. `:said` takes the place of that interface's method: it does not
  # count again, but other methods are not the only ones that may run.
  defp said_at_caller({key, steps}, by_id, accesses)
       when is_tuple(key) and is_binary(elem(key, 0)) do
    said? = &(&1 != elem(key, 0) and said?(&1, by_id, accesses))

    {key,
     steps
     |> Enum.map(fn
       {:only, id} -> if said?.(id), do: :said, else: id
       step -> if said?.(step), do: :said, else: step
     end)
     |> Enum.uniq()}
  end

  defp said_at_caller(step, _by_id, _accesses), do: step

  defp said?(id, by_id, accesses),
    do: is_map_key(accesses, id) and not code?(by_id[id])

  @doc "Whether the map has code of a function."
  @spec code?(Element.t() | nil) :: boolean()
  def code?(function), do: match?(%Element{attributes: %{"control_flow" => %{}}}, function)

  @doc """
  The methods that the dispatched calls of functions may run, by the step of
  the call and by their id, for `narrowed/3`.
  """
  @spec dispatched(t(), [String.t()]) :: %{tuple() => %{(String.t() | :said) => list()}}
  def dispatched(model, functions) do
    for id <- functions,
        step when is_tuple(step) and is_binary(elem(step, 0)) <- all(model, id),
        into: %{} do
      {step,
       Enum.group_by(model.steps[step], fn
         {:outer, id, _gate} -> id
         id -> id
       end)}
    end
  end

  defp all(model, id), do: Map.get(model.steps, id, [])

  @doc "The functions of which the link of an entry says what they do for it."
  @spec named(SdmapReach.named()) :: [String.t()]
  def named(named) do
    ids = for {of, _ids} <- named, do: if(is_tuple(of), do: elem(of, 1), else: of)
    Enum.uniq(ids)
  end

  @doc """
  The steps of functions with only what they call for one entry: `named`
  (`SdmapReach.named/1`) has the ids of the called functions by that of the
  caller. The step of a dispatched call has these ids in place of its number.
  Functions that do the same as always are left out.
  """
  @spec narrowed(t(), map(), SdmapReach.named()) :: %{(String.t() | tuple()) => list()}
  def narrowed(model, dispatched, named) do
    for id <- named(named),
        all = all(model, id),
        kept = Enum.filter(all, &(not is_binary(&1) or &1 in Map.get(named, id, [&1]))),
        {steps, own} = narrowed(kept, dispatched, named[id], model),
        own != %{} or kept != all or is_map_key(named, {:uses, id}),
        reduce: %{} do
      narrowed -> narrowed |> Map.merge(own) |> Map.put(id, steps)
    end
  end

  defp narrowed(steps, _dispatched, nil, _model), do: {steps, %{}}

  defp narrowed(steps, dispatched, ids, model),
    do: Enum.map_reduce(steps, %{}, &serving(&1, dispatched[&1], ids, &2, model))

  defp serving(step, nil, _ids, acc, _model), do: {step, acc}

  defp serving(step, dispatched, ids, acc, model) do
    said? = Enum.any?(ids, &(&1 != elem(step, 0) and said?(&1, model.by_id, model.accesses)))
    said = if said?, do: Map.get(dispatched, :said, []), else: []
    named = for id <- ids, is_map_key(dispatched, id), do: id

    # The names may say nothing about functions that the call may run.
    if said != [] or Enum.any?(named, &CallTargets.counts?(model.targets, model.by_id[&1])) do
      own = put_elem(step, 1, named)
      {own, Map.put(acc, own, said ++ Enum.flat_map(named, &dispatched[&1]))}
    else
      {step, acc}
    end
  end

  @doc "The model for an entry that names `named`, with the steps of `narrowed/3`."
  @spec for_entry(t(), %{(String.t() | tuple()) => list()}, SdmapReach.named()) :: t()
  def for_entry(model, steps, named) do
    accesses =
      for {{:uses, id}, _} <- named, into: model.accesses do
        {id,
         Enum.filter(Map.get(model.accesses, id, []), &SdmapReach.uses?(named, id, &1.dataset))}
      end

    %{model | steps: Map.merge(model.steps, steps), accesses: accesses}
  end

  @doc """
  The model for a function in the transaction of a caller that only reads, if
  that makes a difference (`persists`), else nil.
  """
  @spec reading(t(), String.t()) :: t() | nil
  def reading(model, id) do
    accesses = Map.get(model.accesses, id, [])

    if MapSet.size(model.reading) > 0 and Enum.any?(accesses, & &1.losable?) do
      accesses = for a <- accesses, do: %{a | stored?: a.stored? and not a.losable?}
      %{model | accesses: Map.put(model.accesses, id, accesses)}
    end
  end

  @doc "Whether an operation writes the field of an object to its record."
  @spec writes?(t(), String.t(), String.t(), field()) :: boolean()
  def writes?(model, operation, dataset, field),
    do: operation in Map.get(model.written_on, {dataset, field}, [operation])

  # Each stored field, with the class that the link starts at.
  defp mapped(maps, by_id) do
    for l <- Enum.sort_by(maps, &Link.sort_key/1),
        class = by_id[l.from],
        %{"field" => name, "column" => _} = entry <- l.attributes["fields"] || [],
        do: {{entry["declared_in"] || class.key, name}, class.key, name, entry, l.to}
  end

  # The classes of a list of values: enums, and those whose constants some code asks for.
  defp listed(elements) do
    enums = for %{type: "unit", attributes: %{"kind" => "enum"}} = e <- elements, do: e.key

    for %{attributes: %{"control_flow" => %{"edges" => edges}}} <- elements,
        %{"when" => test} <- edges,
        %{"static" => constant} <- test["in"] || test["not_in"],
        into: MapSet.new(enums),
        do: class_of(constant)
  end

  # The fields that count, by each class that has them.
  defp fields(mapped, followed) do
    followed = MapSet.new(followed, &elem(&1, 1))

    for {{_, name} = field, class, _, entry, _} <- mapped,
        field in followed or entry["key"] == true or entry["version"] == true,
        key <- [{class, name}, field],
        into: %{},
        do: {key, field}
  end

  # The datasets of which to save an object may delete its own record, by a cascade.
  defp losing(accesses) do
    for {_, all} <- accesses,
        %{does: does, dataset: dataset} <- all,
        Enum.any?(does, &(&1.object != nil)),
        Enum.any?(does, &(&1.possible and &1.object == nil and &1.kinds == ["delete"])),
        into: MapSet.new(),
        do: dataset
  end

  # The fields of their classes, also inherited ones, that no column stores, such
  # as a collection that may lose elements, each with the datasets. Code names
  # an inherited field by either class.
  defp parts(losing, mapped, elements) do
    units = for %{type: "unit", key: class, attributes: a} <- elements, into: %{}, do: {class, a}
    above = Map.new(units, fn {class, a} -> {class, List.wrap(a["super"])} end)
    stored = for {field, _, _, _, _} <- mapped, into: MapSet.new(), do: field

    classes =
      for {_, class, _, _, dataset} <- mapped, dataset in losing, uniq: true, do: {class, dataset}

    for {class, dataset} <- classes,
        {owner, _} <- Origins.leading([class], above),
        %{"name" => name} = field <- units[owner]["fields"] || [],
        {owner, name} not in stored and "static" not in (field["access"] || []),
        key <- [{owner, name}, {class, name}],
        uniq: true do
      {key, dataset}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The type of each field of the classes that are mapped.
  defp types(elements, mapped) do
    classes =
      for {{owner, _}, class, _, _, _} <- mapped, c <- [owner, class], into: MapSet.new(), do: c

    for %{type: "unit", key: class, attributes: %{"fields" => fields}} <- elements,
        class in classes,
        %{"name" => name, "type" => type} <- fields,
        into: %{},
        do: {{class, name}, type}
  end

  # One name for the constants of all classes that a column stores the same
  # way, by field.
  defp stored(mapped) do
    texts =
      for {field, _, _, %{"values" => values, "column" => column}, dataset} <- mapped,
          %{"value" => %{"static" => constant}, "stored" => text} <- values,
          do: {{dataset, column, text}, {field, constant}}

    for {_, same} <- Enum.group_by(texts, &elem(&1, 0), &elem(&1, 1)),
        first = same |> Enum.map(&elem(&1, 1)) |> Enum.min(),
        {field, constant} <- same,
        constant != first,
        reduce: %{} do
      stored ->
        put_in(stored, [Access.key(field, %{}), {:static, constant}], first)
    end
  end

  # The operations that write a field, by dataset and field, if not each does.
  defp written_on(mapped) do
    for {field, _, _, %{"written_on" => on}, dataset} <- mapped,
        into: %{},
        do: {{dataset, field}, on}
  end

  # By dataset, the fields of the key and the version: `{field, name, key?, generated?}`.
  defp marked(mapped) do
    for(
      {field, _, name, entry, dataset} <- mapped,
      entry["key"] || entry["version"],
      uniq: true,
      do: {dataset, {field, name, entry["key"] == true, entry["generated"] == true}}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp accesses(links, by_id) do
    links
    |> Enum.sort_by(&Link.sort_key/1)
    |> Enum.group_by(& &1.from, fn l ->
      %{
        dataset: l.to,
        does: does(l),
        nodes: l.attributes["nodes"] || [],
        possible: SdmapReach.unsure?(l),
        stored?: not SdmapReach.unstored?(l),
        losable?: SdmapReach.losable?(l, by_id[l.to]),
        undone?: SdmapReach.undone?(l)
      }
    end)
  end

  defp does(%Link{attributes: %{"operations" => operations}}) do
    operations
    |> Enum.group_by(&{&1["object"], &1["where"], &1["runs"]})
    |> Enum.sort()
    |> Enum.map(fn {{object, where, runs}, several} ->
      %{
        kinds: several |> Enum.map(& &1["operation"]) |> Enum.sort(),
        object: object,
        where: where,
        possible: runs == "possible",
        if_unset: Enum.find_value(several, & &1["if_unset"]),
        result?: Enum.any?(several, &(&1["result"] == "object"))
      }
    end)
  end

  defp does(%Link{type: type}) do
    kinds = if type == "reads", do: ["read"], else: []
    [%{kinds: kinds, object: nil, where: nil, possible: false, if_unset: nil, result?: false}]
  end
end
