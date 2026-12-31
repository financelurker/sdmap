# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.State do
  @moduledoc """
  What a function did up to a place in its code, whatever way led there: for
  each field of each object and record, what it may be by what it was when the
  function began (`SdmapLifecycle.Table`).

  An object is known by where it comes from: `:this`, a parameter, a `create`
  node or a record of a dataset. A record is known by its key, if that is
  a constant or a parameter; else each access has one of its own. That the
  same key means the same record is what the results assume, and that
  different ones mean different records.

  `nil` stands for a way that the code cannot take.
  """

  alias SdmapLifecycle.{Model, Table}

  @type row :: {:row, String.t(), term()}
  @type object :: :this | {:param, non_neg_integer()} | {:new, term()} | row()

  @typedoc "Why something is only possible, and where in the code: a function's id and a line."
  @type why :: {String.t(), {String.t(), non_neg_integer() | nil}}

  # `memory` has the fields of objects, each with a tag for the last change
  # and where the code made it; `data` those of records, and with nil
  # whether there is one. The code has objects of the records in `named`,
  # and several of those in `doubled`, which may be the same one. `later` has what is saved of objects that the
  # caller knows better, by object and dataset. Of what is only possible, `accesses` has why. With
  # `limits`, more is asked for before than the tables say. `stirred` has what
  # any record of a dataset may have got, by column, `strayed` what any object
  # may have got, by field, with a tag and place as in `memory`. `wrote` has the calls
  # that wrote to each dataset, without those known to have given nothing. `forgotten`
  # says that the values were too many, and all that the function may set is `strayed`. `cut`
  # says that the map leaves out a part of a condition.
  defstruct memory: %{},
            data: %{},
            loaded: MapSet.new(),
            named: MapSet.new(),
            doubled: MapSet.new(),
            records: %{},
            later: %{},
            arguments: %{},
            accesses: %{},
            loose: %{},
            stirred: %{},
            strayed: %{},
            limits: nil,
            open: nil,
            unstored: %{},
            wrote: %{},
            failed: nil,
            forgotten: false,
            cut: false

  @type t :: %__MODULE__{}

  # ---- Fields ----

  @doc "The field of an object: its table, the tag of its last change and the place of it."
  @spec field(t(), object(), Model.field(), Model.t()) :: {Table.t(), term(), term()}
  def field(state, object, field, model) do
    case state.memory do
      %{{^object, ^field} => found} ->
        found

      _ ->
        table = initial(state, object, field, model)

        # A new object that was there before has them in `memory`.
        case not match?({:new, _}, object) && state.strayed[field] do
          {values, tag, place} -> {Table.add(table, values), tag, place}
          _ -> {table, 0, nil}
        end
    end
  end

  defp initial(state, {:row, dataset, _} = row, field, model),
    do: data(state, row, model.columns[{dataset, field}])

  defp initial(state, {:new, _} = object, _field, _model),
    do: %{else: if(state.memory[{object, :known}], do: [{:constant, "null"}], else: [:unknown])}

  defp initial(_state, _object, _field, _model), do: Table.field()

  @doc "The column of a record, or with nil whether there is one."
  @spec data(t(), row(), String.t() | nil) :: Table.t()
  def data(state, row, column) do
    case state.data do
      %{{^row, ^column} => table} ->
        table

      %{{^row, nil} => table} ->
        table

      _ ->
        if match?({_, _, {:fresh, _}}, row),
          do: %{else: [], absent: [:absent]},
          else: Table.map(Table.record(), &either(&1, stirred(state, row, column)))
    end
  end

  @spec put_field(t(), object(), Model.field(), {Table.t(), term(), term()}) :: t()
  def put_field(state, object, field, found),
    do: %{state | memory: Map.put(state.memory, {object, field}, found)}

  @spec put_data(t(), row(), String.t() | nil, Table.t()) :: t()
  def put_data(state, row, column, table),
    do: %{state | data: Map.put(state.data, {row, column}, table)}

  # ---- Ways the code cannot take ----

  @doc "The state without the values of a record before from which the code does not get here."
  @spec agree(t(), row(), Model.t()) :: t() | nil
  def agree(state, {:row, dataset, _} = row, model) do
    fields = for {{^row, f}, _} <- state.memory, is_map_key(model.columns, {dataset, f}), do: f

    state =
      Enum.reduce(fields, state, fn field, state ->
        column = model.columns[{dataset, field}]
        {memory, tag, place} = field(state, row, field, model)
        {memory, data} = Table.agree(memory, data(state, row, column))
        state |> put_field(row, field, {memory, tag, place}) |> put_data(row, column, data)
      end)

    state = put_data(state, row, nil, data(state, row, nil))

    tables =
      for({{^row, _}, t} <- state.data, do: t) ++
        for {{^row, _}, {t, _, _}} <- state.memory, do: t

    case for from <- [:absent, :present], Enum.all?(tables, &Table.from?(&1, from)), do: from do
      [] -> nil
      [_, _] -> state
      [:absent] -> each_table(state, row, &Table.drop_present/1)
      [:present] -> each_table(state, row, &Table.drop(&1, [:absent]))
    end
  end

  defp each_table(state, row, fun) do
    data = Map.new(state.data, fn {k, t} -> {k, if(elem(k, 0) == row, do: fun.(t), else: t)} end)

    memory =
      Map.new(state.memory, fn
        {{^row, _} = key, {t, tag, place}} -> {key, {fun.(t), tag, place}}
        other -> other
      end)

    %{state | data: data, memory: memory}
  end

  # ---- Records ----

  @doc "The state where a record was read, and whether there is one."
  @spec load(t(), row(), term(), Model.t()) :: {t(), Table.t()}
  def load(state, row, tag, model) do
    there? = data(state, row, nil)

    # An object of the record that the code has changed may be this one or not.
    state =
      for {{^row, field}, {table, _, place}} <- state.memory, reduce: state do
        state ->
          case data(state, row, model.columns[{elem(row, 1), field}]) do
            ^table -> state
            stored -> put_field(state, row, field, {Table.union(table, stored), tag, place})
          end
      end

    {%{put_data(state, row, nil, there?) | loaded: MapSet.put(state.loaded, row)}, there?}
  end

  @doc "The state where the code has got one more object of a record."
  @spec name(t(), row()) :: t()
  def name(state, row) do
    if row in state.named,
      do: %{state | doubled: MapSet.put(state.doubled, row)},
      else: %{state | named: MapSet.put(state.named, row)}
  end

  @doc "The state where there is a record, or none, if `there?` still tells that."
  @spec there(t(), row(), Table.t(), boolean(), Model.t()) :: t() | nil
  def there(state, row, there, present?, model) do
    if data(state, row, nil) == there,
      do: state |> put_data(row, nil, Table.keep_present(there, present?)) |> agree(row, model),
      else: state
  end

  @doc "The state where the object of a record keeps what it holds, whatever happens to the record."
  @spec hold(t(), row(), Model.t()) :: t()
  def hold(state, {:row, dataset, _} = row, model) do
    if row in state.loaded,
      do:
        Enum.reduce(
          Map.get(model.followed, dataset, []),
          state,
          &put_field(&2, row, &1, field(&2, row, &1, model))
        ),
      else: state
  end

  @doc "The state after code that may have set any object and record of these fields and datasets."
  @spec disturb(
          t(),
          term(),
          why(),
          %{Model.field() => [Table.value()]},
          %{String.t() => [Table.value()]},
          Model.t()
        ) ::
          t()
  def disturb(state, tag, {_, place}, sets, datasets, model) do
    stirred =
      for {dataset, ends} <- datasets, into: %{} do
        columns =
          for field <- Map.get(model.followed, dataset, []),
              into: %{nil => :ordsets.from_list(ends)},
              do: {model.columns[{dataset, field}], saved(Map.get(sets, field, []), ends)}

        {dataset, columns}
      end

    rows = for {row, nil} <- Map.keys(state.data), do: row
    state = rows |> Enum.reduce(state, &hold(&2, &1, model)) |> stir(stirred, [], model)
    strayed = Map.new(sets, fn {field, values} -> {field, {values, tag, place}} end)
    stray(state, strayed, fn _object, _field -> false end, model)
  end

  @doc """
  The state after code that may have set the fields of any object to the values
  `strayed`, but for the objects and fields that `except` tells.
  """
  @spec stray(
          t(),
          %{Model.field() => {[Table.value()], term(), term()}},
          (object(), Model.field() -> boolean()),
          Model.t()
        ) :: t()
  def stray(state, strayed, _except, _model) when strayed == %{}, do: state

  def stray(state, strayed, except, model) do
    state =
      for {object, field} <- held(state, Map.keys(strayed), model),
          not except.(object, field),
          reduce: state do
        state ->
          {values, tag, place} = strayed[field]
          {table, _, _} = field(state, object, field, model)
          put_field(state, object, field, {Table.add(table, values), tag, place})
      end

    stored_any(%{state | strayed: Map.merge(state.strayed, strayed, &strayed/3)}, strayed, model)
  end

  @doc """
  The state where objects with the values `strayed` may have been stored: each
  may have a record, which may be written later without an access of the map.
  """
  @spec stored_any(t(), %{Model.field() => {[Table.value()], term(), term()}}, Model.t()) :: t()
  def stored_any(state, strayed, model) do
    stirred =
      for {field, {values, _, _}} <- strayed,
          dataset <- Map.get(model.followed_in, field, []),
          Model.writes?(model, "update", dataset, field),
          reduce: %{},
          do: (acc -> stirred_by(acc, %{dataset => %{model.columns[{dataset, field}] => values}}))

    stir(state, stirred, [], model)
  end

  # The objects that have one of these fields, with it, but for those that
  # `field/4` tells of without.
  defp held(state, fields, model) do
    for({object, {_, _} = field} <- Map.keys(state.memory), field in fields, do: {object, field}) ++
      for {{object, :known}, class} <- state.memory,
          is_binary(class),
          {_, name} = field <- fields,
          model.fields[{class, name}] == field,
          do: {object, field}
  end

  defp strayed(_field, {one, _, _}, {other, tag, place}),
    do: {:ordsets.union(one, other), tag, place}

  @doc """
  The state after code that may have given any record of some datasets the
  values `stirred`, but for the records `except`.
  """
  @spec stir(t(), %{String.t() => %{(String.t() | nil) => [Table.value()]}}, [row()], Model.t()) ::
          t()
  def stir(state, stirred, _except, _model) when stirred == %{}, do: state

  def stir(state, stirred, except, model) do
    rows =
      for {{_, dataset, _} = row, nil} <- Map.keys(state.data) -- Enum.map(except, &{&1, nil}),
          is_map_key(stirred, dataset),
          do: row

    state = Enum.reduce(rows, state, &hold(&2, &1, model))

    state =
      for {_, dataset, _} = row <- rows, {column, values} <- stirred[dataset], reduce: state do
        state ->
          put_data(state, row, column, Table.map(data(state, row, column), &either(&1, values)))
      end

    %{state | stirred: stirred_by(state.stirred, stirred)}
  end

  defp stirred(state, {_, dataset, _}, column) do
    case state.stirred do
      %{^dataset => %{^column => values}} -> values
      %{^dataset => %{nil => values}} -> values
      _ -> []
    end
  end

  defp stirred_by(one, other) do
    Map.merge(one, other, fn _, a, b ->
      Map.merge(a, b, fn _, a, b -> :ordsets.union(a, b) end)
    end)
  end

  # What is saved holds one of the values that the code sets.
  defp saved([], ends), do: :ordsets.from_list(ends)
  defp saved(values, ends), do: :ordsets.from_list(values ++ (ends -- [:unknown]))

  # A record may come to be only with a value.
  defp either([], _values), do: []
  defp either(now, values), do: now ++ values

  # ---- Joining ----

  @doc "The state where the ways of all the states meet, at the place `tag`."
  @spec join([t()], term(), Model.t()) :: t() | nil
  def join([], _tag, _model), do: nil
  def join([state], _tag, _model), do: state

  def join([one, other | rest], tag, model),
    do: join([both(one, other, {:either, tag}, model) | rest], tag, model)

  defp both_strayed(one, other, tag) do
    Map.merge(one.strayed, other.strayed, fn field, {_, tag1, _} = a, {_, tag2, _} = b ->
      strayed(field, a, put_elem(b, 1, if(tag1 == tag2, do: tag1, else: tag)))
    end)
  end

  defp both(state, state, _tag, _model), do: state

  defp both(one, other, tag, model) do
    memory =
      for key <- keys(one.memory, other.memory),
          into: %{},
          do: {key, either_field(key, one, other, tag, model)}

    data =
      for {row, column} = key <- keys(one.data, other.data),
          into: %{},
          do: {key, Table.union(data(one, row, column), data(other, row, column))}

    %__MODULE__{
      memory: memory,
      data: data,
      loaded: MapSet.union(one.loaded, other.loaded),
      named: MapSet.union(one.named, other.named),
      doubled: MapSet.union(one.doubled, other.doubled),
      records: Map.filter(one.records, fn {object, row} -> other.records[object] == row end),
      later: later(one, other),
      arguments:
        for(
          i <- keys(one.arguments, other.arguments),
          into: %{},
          do: {i, Table.union(argument(one, i), argument(other, i))}
        ),
      accesses: either_access(with_later(one, other), with_later(other, one)),
      stirred: stirred_by(one.stirred, other.stirred),
      strayed: both_strayed(one, other, tag),
      loose: Map.merge(one.loose, other.loose, fn _, a, b -> loose(a, b) end),
      limits: one.limits || other.limits,
      open: one.open || other.open,
      unstored: Map.merge(one.unstored, other.unstored),
      wrote: Map.merge(one.wrote, other.wrote, fn _, a, b -> MapSet.union(a, b) end),
      failed: one.failed || other.failed,
      forgotten: one.forgotten and other.forgotten,
      cut: one.cut or other.cut
    }
  end

  defp either_field({_, :known} = key, one, other, _tag, _model),
    do: one.memory[key] && other.memory[key]

  defp either_field({object, field}, one, other, tag, model) do
    {t1, tag1, place1} = field(one, object, field, model)
    {t2, tag2, place2} = field(other, object, field, model)
    {Table.union(t1, t2), if(tag1 == tag2, do: tag1, else: tag), place1 || place2}
  end

  @doc "Whether, for all that the states tell of what was before, it may lead to both."
  @spec meet?(t() | nil, t()) :: boolean()
  def meet?(nil, _other), do: false

  def meet?(one, other) do
    Enum.all?(one.data, fn {key, table} ->
      case other.data do
        %{^key => with_} -> Table.meet?(table, with_)
        _ -> true
      end
    end) and
      Enum.all?(one.arguments, fn {i, table} -> Table.meet?(table, argument(other, i)) end)
  end

  defp keys(one, other), do: Enum.uniq(Map.keys(one) ++ Map.keys(other))

  @doc "The values of a parameter from which the code gets here."
  @spec argument(t(), non_neg_integer() | :this) :: Table.t()
  def argument(state, index), do: Map.get(state.arguments, index, Table.field())

  # What only one of the ways saves may be saved or not.
  defp later(one, other) do
    for key <- keys(one.later, other.later), into: %{} do
      {key,
       case {one.later[key], other.later[key]} do
         {nil, saved} -> %{saved | sure?: false}
         {saved, nil} -> %{saved | sure?: false}
         {a, b} -> together(a, b)
       end}
    end
  end

  defp together(a, b) do
    fields =
      for field <- keys(a.fields, b.fields), into: %{} do
        # One that was not set before the object is saved is as it was.
        [one, other] = for s <- [a, b], do: Map.get(s.fields, field, Table.field())
        {field, Table.union(one, other)}
      end

    access = %{a.access | kinds: :ordsets.union(a.access.kinds, b.access.kinds)}

    %{access: access, fields: fields, sure?: a.sure? and b.sure?}
  end

  # What one way has left to the caller and the other has done, both do.
  defp with_later(state, other) do
    for {{_, dataset}, %{sure?: true, access: %{kinds: kinds}}} <- state.later,
        other.accesses[{dataset, kinds}] == :sure,
        into: state.accesses,
        do: {{dataset, kinds}, :sure}
  end

  defp either_access(one, other) do
    for key <- keys(one, other), into: %{} do
      {key,
       case {one[key], other[key]} do
         {:sure, :sure} -> :sure
         {a, b} -> why(a, b)
       end}
    end
  end

  defp why({:possible, nil}, {:possible, _} = why), do: why
  defp why({:possible, _} = why, _), do: why
  defp why(_, {:possible, _} = why), do: why
  defp why(_, _), do: {:possible, nil}

  @doc "An access that code surely makes, or possibly, with why."
  @spec put_access(t(), {String.t(), [String.t()]}, :sure | {:possible, why() | nil}) :: t()
  def put_access(state, key, sure) do
    %{
      state
      | accesses: Map.update(state.accesses, key, sure, &if(&1 == :sure, do: &1, else: sure))
    }
  end

  @doc "The state where what is written to a dataset may not be stored, and why."
  @spec unstored(t(), String.t(), why()) :: t()
  def unstored(state, dataset, why),
    do: %{state | unstored: Map.put_new(state.unstored, dataset, why)}

  @doc "Values that code asks for or sets, where the map does not tell on which object."
  @spec put_loose(t(), Model.field(), {[Table.value()], [Table.value()]}, why()) :: t()
  def put_loose(state, field, {asked, set}, why),
    do: %{
      state
      | loose: Map.update(state.loose, field, {asked, set, why}, &loose(&1, {asked, set, why}))
    }

  defp loose({asked, set, why}, {more, others, _}),
    do: {:ordsets.union(asked, more), :ordsets.union(set, others), why}
end
