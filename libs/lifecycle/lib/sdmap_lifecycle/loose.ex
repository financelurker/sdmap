# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Loose do
  @moduledoc """
  All that a function may do with stored data, with all that it calls, in
  whatever order: its accesses, and the values that it asks fields for and
  sets, without which leads to which. This holds for any code, such as loops,
  recursion and code that catches exceptions.

  The caller knows more of what it hands over: values that a function gets are
  known by the parameter, and `given` says as which parameters it gets
  objects that it saves in a dataset. `nothing?` says whether its code may return `null`.
  """

  alias SdmapLifecycle.{Answer, Model, Plan, Table, Value}

  # A function that reaches more names the first ones, and `more?` says so. `cut`
  # names the datasets and fields left out; it is not handed on to what calls it.
  @max_accesses 1_024
  @max_fields 64
  @this %{"this" => true}
  @null %{"constant" => "null"}

  defstruct accesses: MapSet.new(),
            fields: %{},
            given: [],
            touches: [],
            rejects?: false,
            nothing?: false,
            more?: false,
            cut: MapSet.new()

  @type t :: %__MODULE__{
          accesses: MapSet.t({String.t(), [String.t()]}),
          fields: %{Model.field() => {[Table.value()], [Table.value()]}},
          given: [{String.t(), non_neg_integer()}],
          touches: [{String.t(), :this | :other}],
          rejects?: boolean(),
          nothing?: boolean(),
          more?: boolean(),
          cut: MapSet.t(String.t() | Model.field())
        }

  @doc "Whether the code does nothing with stored data."
  @spec none?(t()) :: boolean()
  def none?(loose), do: Enum.empty?(loose.accesses) and loose.fields == %{}

  @doc "What either does."
  @spec union(t(), t()) :: t()
  def union(loose, loose), do: loose

  def union(one, other) do
    {accesses, cut} = one.accesses |> MapSet.union(other.accesses) |> cut(@max_accesses)

    {fields, cut_fields} =
      one.fields
      |> Map.merge(other.fields, fn _, {a1, s1}, {a2, s2} ->
        {values(a1 ++ a2), values(s1 ++ s2)}
      end)
      |> cut(@max_fields)

    cut = for {name, _} <- cut ++ cut_fields, into: MapSet.union(one.cut, other.cut), do: name

    %__MODULE__{
      accesses: accesses,
      fields: fields,
      given: :ordsets.union(one.given, other.given),
      touches: :ordsets.union(one.touches, other.touches),
      rejects?: one.rejects? or other.rejects?,
      nothing?: one.nothing? or other.nothing?,
      more?: Enum.any?(cut) or one.more? or other.more?,
      cut: cut
    }
  end

  # The first ones, and the others, if there are more.
  defp cut(found, max) do
    if Enum.count(found) <= max do
      {found, []}
    else
      {first, others} = found |> Enum.sort() |> Enum.split(max)
      {Enum.into(first, if(is_struct(found), do: MapSet.new(), else: %{})), others}
    end
  end

  defp values(list) do
    values = :ordsets.from_list(list)
    if length(values) > 32, do: [:unknown], else: values
  end

  @doc "What code does whose caller the map does not tell: it gets any values and objects."
  @spec forget(t(), Model.t()) :: t()
  def forget(loose, model),
    do: resolve(%{loose | touches: others(loose)}, fn _ -> :unknown end, model)

  defp others(loose), do: for({dataset, _} <- loose.touches, uniq: true, do: {dataset, :other})

  @doc "What code does that gets these values."
  @spec resolve(t(), (non_neg_integer() -> Value.t()), Model.t()) :: t()
  def resolve(%{given: given} = loose, argument, model) do
    fields =
      Map.new(loose.fields, fn {field, {asked, set}} ->
        {field, {asked, set |> Enum.flat_map(&filled(&1, field, argument, model)) |> values()}}
      end)

    loose = %{loose | fields: fields, given: []}

    Enum.reduce(given, loose, fn {dataset, i}, loose ->
      case argument.(i) do
        {:param, j} -> %{loose | given: :ordsets.add_element({dataset, j}, loose.given)}
        {:obj, _} -> loose
        {:found, _, _} -> loose
        _ -> union(loose, %__MODULE__{fields: anything(dataset, model)})
      end
    end)
  end

  # An object that the map does not know may hold any values.
  defp anything(dataset, model),
    do:
      for(field <- Map.get(model.followed, dataset, []), into: %{}, do: {field, {[], [:unknown]}})

  defp filled({:param, i}, field, argument, model), do: Value.stored(argument.(i), field, model)
  defp filled(value, _field, _argument, _model), do: [value]

  @doc "What a function does by itself and with what it calls, of which `known` has what that does."
  @spec of(Plan.t(), %{term() => t()}, (String.t() -> Value.t() | nil), Model.t()) :: t()
  def of(plan, known, returned, model) do
    rest = for step <- plan.rest, loose = known[step], do: forget(loose, model)

    unplaced =
      for %{nodes: []} = access <- Map.get(model.accesses, plan.id, []),
          does <- access.does,
          do: access(access, does, model)

    whole = parts(plan, known, returned, model, fn _ -> :whole end)
    loose = Enum.reduce(rest ++ unplaced, whole[:whole] || %__MODULE__{}, &union(&2, &1))
    %{loose | nothing?: nothing?(plan, known, Map.get(model.accesses, plan.id, []))}
  end

  # Whether the code shows that it may return null: it says so, has it from code that
  # does or that gets null (`orElse(null)`), or returns what it reads.
  defp nothing?(plan, known, accesses) do
    reading = Enum.filter(accesses, fn a -> Enum.any?(a.does, &("read" in &1.kinds)) end)
    read = MapSet.new(Enum.flat_map(reading, & &1.nodes))
    nodes = Map.new(plan.nodes)

    values =
      for {_, %{"kind" => "return", "value" => %{} = value}} <- plan.nodes,
          one <- value["one_of"] || [value],
          do: one

    (plan.nodes == [] and reading != []) or
      Enum.any?(values, fn
        %{"node" => i} when is_map_key(plan.calls, i) ->
          match?(%{nothing?: true}, known[Plan.function(elem(plan.calls[i], 1))])

        %{"node" => i} ->
          i in read or @null in (nodes[i]["from"] || [])

        value ->
          value == @null
      end)
  end

  @doc "The same for parts of its code: `part` tells to which one a node belongs, or nil."
  @spec parts(
          Plan.t(),
          %{term() => t()},
          (String.t() -> Value.t() | nil),
          Model.t(),
          (non_neg_integer() -> part | nil)
        ) :: %{part => t()}
        when part: term()
  def parts(plan, known, returned, model, part) do
    accesses =
      for access <- Map.get(model.accesses, plan.id, []),
          does <- access.does,
          loose = access(access, does, model),
          i <- access.nodes,
          do: {i, loose}

    {nodes, values} =
      Enum.map_reduce(plan.nodes, %{}, fn {i, node}, values ->
        {loose, value} = node(node, i, values, plan, known, returned, model)
        {{i, loose}, Map.put(values, i, value)}
      end)

    tests =
      for({i, edges} <- plan.next, %{"when" => test} <- edges, do: {i, test}) ++
        for {i, %{"throws_if" => test}} <- plan.nodes, do: {i, test}

    tests = for {i, test} <- tests, do: {i, asked(test, values, plan, model)}

    touches =
      for {i, %{"kind" => kind, "field" => name} = node} when kind in ["read", "write"] <-
            plan.nodes,
          dataset <- Map.get(model.parts, {node["class"] || plan.class, name}, []) do
        touched = {dataset, if(node["of"] == @this, do: :this, else: :other)}
        {i, %__MODULE__{touches: [touched]}}
      end

    for {i, loose} <- Enum.concat([accesses, nodes, tests, touches]),
        name = part.(i),
        reduce: %{},
        do: (parts -> Map.update(parts, name, loose, &union(&1, loose)))
  end

  defp access(%{dataset: dataset} = access, does, model) do
    given = if i = does.object["parameter"], do: [{dataset, i}], else: []

    # All of it is only possible: one access, whatever of it is on its own, too.
    same = Enum.filter(access.does, &({&1.object, &1.where} == {does.object, does.where}))
    kinds = same |> Enum.flat_map(& &1.kinds) |> Enum.sort() |> Enum.uniq()

    %__MODULE__{
      accesses: MapSet.new([{dataset, kinds}]),
      fields: stored(does, dataset, model),
      given: given
    }
  end

  # The fields that an access gives values that only the framework or the
  # database knows, or that the map does not tell.
  defp stored(%{kinds: kinds}, _dataset, _model) when kinds in [["read"], ["delete"]], do: %{}
  defp stored(%{object: nil}, dataset, model), do: anything(dataset, model)

  defp stored(%{kinds: kinds}, dataset, model) do
    if kinds == ["update"],
      do: %{},
      else:
        Map.reject(anything(dataset, model), fn {field, _} ->
          Model.writes?(model, "create", dataset, field)
        end)
  end

  defp asked(test, values, plan, model) do
    with {:field, _, field, _} <- Value.read(test["tests"], values, plan.class, model),
         {_, _} = asked <- Answer.asked(test, &Value.read(&1, values, plan.class, model)),
         {_, constants} <- Value.asked(asked, field, model) do
      %__MODULE__{fields: %{field => {:ordsets.from_list(constants), []}}}
    else
      _ -> %__MODULE__{}
    end
  end

  defp node(%{"kind" => "throw"}, _i, _values, _plan, _known, _returned, _model),
    do: {%__MODULE__{rejects?: true}, :unknown}

  defp node(%{"kind" => "read"} = node, _i, values, plan, _known, _returned, model),
    do: {%__MODULE__{}, Value.field(node, values, plan.class, model)}

  defp node(%{"kind" => "write"} = node, _i, values, plan, _known, _returned, model) do
    case Value.field(node, values, plan.class, model) do
      {:field, _, field, _} ->
        set = node["value"] |> Value.read(values, plan.class, model) |> Value.stored(field, model)
        {%__MODULE__{fields: %{field => {[], set}}}, :unknown}

      _ ->
        {%__MODULE__{}, :unknown}
    end
  end

  defp node(%{"kind" => kind} = node, i, values, plan, known, returned, model)
       when kind in ["call", "create"] do
    on =
      if kind == "create",
        do: {:obj, {:new, i}},
        else: Value.read(node["on"], values, plan.class, model)

    argument = Value.arguments(node, values, plan.class, model)

    {loose, value} =
      case plan.calls[i] do
        {:one, callee} ->
          {resolve(Map.get(known, Plan.function(callee), %__MODULE__{}), argument, model),
           Value.returned(returned.(callee), on, argument)}

        {_why, step} ->
          loose = known |> Map.get(step, %__MODULE__{}) |> forget(model)
          {resolve(loose, argument, model), :unknown}

        nil ->
          {%__MODULE__{}, Value.read(node["same_as"], values, plan.class, model)}
      end

    {touching(loose, node), if(kind == "create", do: on, else: value)}
  end

  defp node(_node, _i, _values, _plan, _known, _returned, _model), do: {%__MODULE__{}, :unknown}

  # What a call touches of the object that the code itself runs on. A new
  # object has lost nothing, whatever its own code sets.
  defp touching(loose, %{"kind" => "create"}),
    do: %{loose | touches: for({_, :other} = other <- loose.touches, do: other)}

  defp touching(loose, %{"on" => @this}), do: loose
  defp touching(loose, %{"constructor" => true}), do: loose
  defp touching(loose, _call), do: %{loose | touches: others(loose)}
end
