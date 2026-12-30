# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Saving do
  @moduledoc """
  What an access does to the records of a dataset, by the object that it gets:

  | Object | Saving it |
  |---|---|
  | of a record | updates that |
  | new, with none of the fields `if_unset` set | creates a record |
  | new, with one of them set | creates the record with this key, or updates it |
  | from the caller | is left to the caller (`later` of the state) |
  | any other | creates or updates a record, possibly |
  """

  alias SdmapLifecycle.{Model, State, Table, Value}

  @null {:constant, "null"}

  @doc "The state after an access, or nil if the code does not get past it, and what it returns."
  @spec access(
          State.t(),
          Model.access(),
          (map() | nil -> Value.t()),
          term(),
          State.why(),
          Model.t()
        ) ::
          {State.t() | nil, Value.t()}
  def access(state, access, value, tag, why, model) do
    given? = Enum.any?(access.does, &(&1.object != nil))

    Enum.reduce(access.does, {state, :unknown}, fn
      _does, {nil, value} ->
        {nil, value}

      # Saving the object may delete records, too, and the map does not tell which.
      %{possible: true, kinds: ["delete"], object: nil, where: nil}, {before, last} when given? ->
        {State.put_access(before, {access.dataset, ["delete"]}, {:possible, nil}), last}

      does, {before, last} ->
        {now, returned} = does(before, access.dataset, does, value, tag, why, model)

        now =
          if now != nil and (access.possible or does.possible or not access.stored?),
            do: State.join([before, now], tag, model),
            else: now

        now =
          if now != nil and not access.stored?,
            do: State.unstored(now, access.dataset, {"transaction", elem(why, 1)}),
            else: now

        {now, if(returned == :unknown, do: last, else: returned)}
    end)
  end

  defp does(state, dataset, %{object: object} = does, value, tag, why, model)
       when object != nil do
    case Value.object(value.(object)) do
      nil ->
        {unknown(state, dataset, does.kinds, tag, why, model), :unknown}

      object ->
        save = %{dataset: dataset, kinds: does.kinds, if_unset: does.if_unset}
        {save(state, object, save, tag, why, model), :unknown}
    end
  end

  defp does(
         state,
         dataset,
         %{where: [%{"field" => name, "value" => key}]} = does,
         value,
         tag,
         why,
         model
       ) do
    row = {:row, dataset, key(dataset, name, value.(key), tag, model)}

    case does.kinds do
      ["read"] ->
        {state, there} = State.load(state, row, tag, model)
        found = if does.result?, do: {:found, row, there}, else: :unknown
        {State.put_access(state, {dataset, ["read"]}, :sure), found}

      ["delete"] ->
        {state |> State.put_access({dataset, ["delete"]}, :sure) |> delete(row, model), :unknown}

      kinds ->
        {anything(state, dataset, kinds, tag, why, model), :unknown}
    end
  end

  defp does(state, dataset, %{kinds: ["read"]}, _value, _tag, _why, _model),
    do: {State.put_access(state, {dataset, ["read"]}, :sure), :unknown}

  defp does(state, dataset, does, _value, tag, why, model),
    do: {anything(state, dataset, does.kinds, tag, why, model), :unknown}

  # The key of the record, if it is asked for by its key.
  defp key(dataset, name, value, tag, model) do
    case for {_, field, true, _} <- Map.get(model.keys, dataset, []), uniq: true, do: field do
      [^name] -> known_key(value) || {:at, tag}
      _ -> {:at, tag}
    end
  end

  defp known_key({:param, _} = parameter), do: parameter
  defp known_key({:constant, _} = constant), do: constant
  defp known_key(_value), do: nil

  # Code that accesses records of which the map does not tell which, or
  # what it stores there.
  defp anything(state, dataset, kinds, tag, why, model) do
    ends = [:unknown | if(kinds == [] or "delete" in kinds, do: [:absent], else: [])]
    fields = if kinds == ["delete"], do: [], else: Map.get(model.followed, dataset, [])

    fields
    |> Enum.reduce(state, &State.put_loose(&2, &1, {[], [:unknown]}, why))
    |> State.disturb(tag, why, %{}, %{dataset => ends}, model)
    |> State.put_access({dataset, kinds}, :sure)
  end

  @doc "The state after an object that the map does not know is saved."
  @spec unknown(State.t(), String.t(), [String.t()], term(), State.why(), Model.t()) :: State.t()
  def unknown(state, dataset, kinds, tag, why, model),
    do:
      state
      |> anything(dataset, kinds, tag, why, model)
      |> State.put_access({dataset, kinds}, :sure)
      |> Map.update!(:open, &(&1 || why))

  @doc "The state after an object is saved or deleted."
  @spec save(State.t(), State.object(), map(), term(), State.why(), Model.t()) :: State.t() | nil
  # It is saved and deleted, or either, and the map does not tell the order.
  def save(state, object, %{kinds: [_, _ | _] = kinds} = save, tag, why, model)
      when elem(object, 0) in [:row, :new] do
    if "delete" in kinds,
      do: unknown(state, save.dataset, kinds, tag, why, model),
      else: saved(state, object, save, tag, why, model)
  end

  def save(state, object, save, tag, why, model),
    do: saved(state, object, save, tag, why, model)

  defp saved(state, {:row, dataset, _} = row, %{dataset: dataset} = save, tag, why, model) do
    gone? = :absent in Table.values(State.data(state, row, nil))

    cond do
      save.kinds == ["delete"] ->
        state |> State.put_access({dataset, ["delete"]}, :sure) |> delete(row, model)

      # The record of the object is deleted: to save it may create it again.
      gone? ->
        unknown(state, dataset, save.kinds, tag, why, model)

      true ->
        kinds = if "update" in save.kinds, do: ["update"], else: save.kinds
        state |> State.put_access({dataset, kinds}, :sure) |> store(row, model)
    end
  end

  defp saved(state, {:row, _, _}, save, tag, why, model),
    do: unknown(state, save.dataset, save.kinds, tag, why, model)

  defp saved(state, {:new, _} = object, %{kinds: ["delete"]} = save, tag, why, model) do
    case state.records do
      %{^object => row} -> saved(state, row, save, tag, why, model)
      _ -> unknown(state, save.dataset, save.kinds, tag, why, model)
    end
  end

  defp saved(state, {:new, _} = object, save, tag, why, model) do
    case state.records do
      %{^object => row} -> again(state, object, row, save, model)
      _ -> create(state, object, save, tag, why, model)
    end
  end

  # An object of the caller, with the fields as they are.
  defp saved(state, object, save, _tag, _why, model) do
    fields =
      for field <-
            Map.keys(state.strayed) ++ for({^object, field} <- Map.keys(state.memory), do: field),
          into: %{},
          do: {field, elem(State.field(state, object, field, model), 0)}

    saved = %{access: save, fields: fields, sure?: true}
    %{state | later: Map.put(state.later, {object, save.dataset}, saved)}
  end

  # The record holds what its object does, and nothing of that is left to save.
  defp store(state, {:row, dataset, _} = row, model) do
    for field <- Map.get(model.followed, dataset, []),
        Model.writes?(model, "update", dataset, field),
        reduce: state do
      state ->
        {table, tag, _} = State.field(state, row, field, model)

        state
        |> State.put_data(row, model.columns[{dataset, field}], table)
        |> State.put_field(row, field, {table, tag, nil})
    end
  end

  # An object that the code has made and saved before.
  defp again(state, object, row, save, model) do
    gone? = :absent in Table.values(State.data(state, row, nil))
    kinds = if gone?, do: save.kinds, else: ["update"]
    state = State.put_access(state, {save.dataset, kinds}, :sure)
    write(state, object, row, save.dataset, [:present], model)
  end

  defp create(state, object, %{dataset: dataset} = save, tag, why, model) do
    keys =
      for {field, _, true, generated?} <- Map.get(model.keys, dataset, []),
          do: {field, generated?}

    key = key_of(state, object, keys, model)
    # A key that the code sets although the framework does may not stay.
    own? = key != :unset and Enum.any?(keys, &elem(&1, 1))

    {kinds, row, from, sure?} =
      case new?(state, object, save, model) do
        {true, sure?} ->
          {["create"], row(dataset, key, {:fresh, tag}), [:absent], sure?}

        # It may lack what the record with its key has, and delete that by a cascade.
        {_, sure?} ->
          {save.kinds, row(dataset, key, {:at, tag}), [:absent, :present],
           sure? and not own? and dataset not in model.losing}
      end

    state = State.put_access(state, {dataset, kinds}, :sure)
    open = if sure?, do: state.open, else: state.open || why

    write(
      %{state | open: open, records: Map.put(state.records, object, row)},
      object,
      row,
      dataset,
      from,
      model
    )
  end

  defp row(dataset, key, other) when key in [:unset, nil], do: {:row, dataset, other}
  defp row(dataset, key, _other), do: {:row, dataset, key}

  # Whether to save the object only creates a record, and whether that is sure.
  defp new?(_state, _object, %{kinds: ["create"], if_unset: nil}, _model), do: {true, true}
  defp new?(_state, _object, %{if_unset: nil}, _model), do: {false, false}

  defp new?(state, object, save, model) do
    set =
      for name <- save.if_unset, do: held(state, object, save.dataset, name, model)

    cond do
      Enum.all?(set, &(&1 == [@null])) -> {true, true}
      Enum.any?(set, &(:unknown not in &1 and @null not in &1)) -> {false, true}
      true -> {false, false}
    end
  end

  defp held(state, object, dataset, name, model) do
    fields = for {field, ^name, _, _} <- Map.get(model.keys, dataset, []), do: field
    known = Enum.find(fields, hd(fields ++ [nil]), &is_map_key(state.memory, {object, &1}))
    if known, do: values(state, object, known, model), else: [:unknown]
  end

  defp values(state, object, field, model),
    do: state |> State.field(object, field, model) |> elem(0) |> Table.values()

  # The key of a new object, `:unset`, or nil if it is not known.
  defp key_of(state, object, keys, model) do
    fields = for {field, _} <- keys, do: field

    case Enum.filter(fields, &is_map_key(state.memory, {object, &1})) do
      [field] ->
        case values(state, object, field, model) do
          [@null] -> :unset
          [value] -> known_key(value)
          _ -> nil
        end

      [] ->
        if state.memory[{object, :known}], do: :unset

      _ ->
        nil
    end
  end

  # The record holds what the object does, whatever it held before.
  defp write(state, object, {:row, dataset, _} = row, dataset, from, model) do
    set = fn table, new, changed -> Table.map(table, &instead(&1, new, changed, from)) end

    there = set.(State.data(state, row, nil), [:unknown], [:unknown])
    state = State.hold(state, row, model)

    state =
      for field <- Map.get(model.followed, dataset, []), reduce: state do
        state ->
          column = model.columns[{dataset, field}]
          values = values(state, object, field, model)
          new = if Model.writes?(model, "create", dataset, field), do: values, else: [:unknown]
          changed = if Model.writes?(model, "update", dataset, field), do: values
          State.put_data(state, row, column, set.(State.data(state, row, column), new, changed))
      end

    state |> State.put_data(row, nil, there) |> State.agree(row, model)
  end

  # A new record gets the values `new`, one that is there `changed`, or with
  # nil stays, if the code gets on from what is there.
  defp instead(now, new, changed, from) do
    present = now -- [:absent]

    if present != [] and :present not in from,
      do: [],
      else:
        if(:absent in now, do: new, else: []) ++
          if(present != [], do: changed || present, else: [])
  end

  defp delete(state, {:row, dataset, _} = row, model) do
    gone = &Table.map(&1, fn now -> if(now == [], do: [], else: [:absent]) end)

    state = State.hold(state, row, model)

    state =
      for field <- Map.get(model.followed, dataset, []), reduce: state do
        state ->
          column = model.columns[{dataset, field}]
          State.put_data(state, row, column, gone.(State.data(state, row, column)))
      end

    state
    |> State.put_data(row, nil, gone.(State.data(state, row, nil)))
    |> State.agree(row, model)
  end
end
