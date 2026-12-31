# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Table do
  @moduledoc """
  What a value may be after some code, by what it was before.

  A table has an entry for each value before that the code tells apart, one
  for any other value (`:else`) and, for what a dataset holds, one for a record
  that is not there (`:absent`). An entry without values says that the code
  does not get there from this value. In

      %{{:static, "Status#NEW"} => [{:static, "Status#PAID"}], :else => [], :absent => []}

  the code only gets to its end with `NEW`, and makes it `PAID`.

  A table never has more than 32 values of its own: past that,
  they go into `:else`, which then says less, but nothing wrong.
  """

  @max_values 32

  @typedoc "A constant, in the form of the specification's values."
  @type constant :: {:static | :constant, String.t()}

  @typedoc """
  A value after: a constant, the parameter of the function, one that is not
  known, no record, or, in `:else`, the value before.
  """
  @type value ::
          constant()
          | {:param, non_neg_integer()}
          | {:held, non_neg_integer()}
          | :unknown
          | :absent
          | :same

  @type t :: %{optional(constant()) => [value()], optional(:else | :absent) => [value()]}

  @typedoc "Which values a test lets pass."
  @type test :: {:in | :not_in, [constant()]}

  @doc "Whatever a record holds stays."
  @spec record() :: t()
  def record, do: %{else: [:same], absent: [:absent]}

  @doc "Whatever the field of an object, or a parameter, holds stays."
  @spec field() :: t()
  def field, do: %{else: [:same]}

  @doc "The values after for a value before."
  @spec at(t(), constant() | :else | :absent) :: [value()]
  def at(table, key) do
    case table do
      %{^key => values} -> values
      _ when key == :absent -> []
      _ -> table.else |> Enum.map(&if(&1 == :same, do: key, else: &1)) |> :ordsets.from_list()
    end
  end

  @doc "The table where a test of the value after passes."
  @spec keep(t(), test()) :: t()
  def keep(table, {_, constants} = test) do
    table |> split(constants) |> map(fn values -> Enum.flat_map(values, &passed(&1, test)) end)
  end

  defp passed(:absent, _test), do: []
  defp passed(:same, {kind, _}), do: if(kind == :in, do: [], else: [:same])

  defp passed({kind, _} = constant, {how, constants}) when kind not in [:param, :held],
    do: if(constant in constants == (how == :in), do: [constant], else: [])

  defp passed(_open, {:in, constants}), do: constants
  defp passed(open, _test), do: [open]

  @doc "The table where there is a record, or an object, or where there is none."
  @spec keep_present(t(), boolean()) :: t()
  def keep_present(table, there?),
    do: map(table, fn values -> Enum.filter(values, &(&1 == :absent != there?)) end)

  @doc "The table after one of `values` is set, wherever there is an object."
  @spec put(t(), [value()]) :: t()
  def put(table, values), do: map(table, &if(&1 -- [:absent] == [], do: [], else: values))

  @doc "The table after one of `values` may have been set."
  @spec add(t(), [value()]) :: t()
  def add(table, values),
    do: map(table, &if(&1 -- [:absent] == [], do: &1, else: &1 ++ values))

  @doc "What holds after code of `next` runs after that of `table`."
  @spec compose(t(), t()) :: t()
  def compose(table, next) do
    table = if :same in table.else, do: split(table, constants(next)), else: table
    map(table, fn values -> Enum.flat_map(values, &through(&1, next)) end)
  end

  defp through(:same, next), do: next.else
  defp through(:absent, next), do: at(next, :absent)

  defp through({kind, _} = constant, next) when kind not in [:param, :held],
    do: at(next, constant)

  defp through(open, next) do
    for {key, values} <- next, key != :absent, v <- values, do: if(v == :same, do: open, else: v)
  end

  @doc "The table where either way was taken."
  @spec union(t(), t()) :: t()
  def union(table, table), do: table

  def union(one, other) do
    for key <- keys([one, other]), into: %{} do
      {key, :ordsets.union(at(one, key), at(other, key))}
    end
    |> limited()
  end

  @doc "Both tables without the values before from which one of them does not get on."
  @spec agree(t(), t()) :: {t(), t()}
  def agree(one, other) do
    keys = keys([one, other])
    gone = for k <- keys, at(one, k) == [] or at(other, k) == [], do: k
    {one, other} = {split(one, keys -- [:else, :absent]), split(other, keys -- [:else, :absent])}
    {drop(one, gone), drop(other, gone)}
  end

  @doc "Whether the code gets on in both tables from one and the same value before."
  @spec meet?(t(), t()) :: boolean()
  def meet?(one, other),
    do: Enum.any?(keys([one, other]), &(at(one, &1) != [] and at(other, &1) != []))

  @doc "The table without entries for `keys`."
  @spec drop(t(), [term()]) :: t()
  def drop(table, keys), do: Enum.reduce(keys, table, &Map.put(&2, &1, []))

  @doc "The table without entries where there was a record before."
  @spec drop_present(t()) :: t()
  def drop_present(table), do: drop(table, Map.keys(table) -- [:absent])

  @doc "The values after for all values before, the value before itself as `:unknown`."
  @spec values(t()) :: [value()]
  def values(table) do
    for({_, values} <- table, v <- values, do: if(v == :same, do: :unknown, else: v))
    |> :ordsets.from_list()
  end

  @doc "Whether the code gets on from a value of a record, or without one."
  @spec from?(t(), :present | :absent) :: boolean()
  def from?(table, :absent), do: at(table, :absent) != []

  def from?(table, :present),
    do: Enum.any?(table, fn {key, values} -> key != :absent and values != [] end)

  @doc "Whether each value before leads to one value after."
  @spec single?(t()) :: boolean()
  def single?(table), do: Enum.all?(table, fn {_, values} -> length(values) < 2 end)

  @doc "The values before from which the code gets on, of what was there."
  @spec passes(t()) :: test()
  def passes(table) do
    {gone, passing} = table |> constants() |> Enum.split_with(&(at(table, &1) == []))
    if at(table, :else) == [], do: {:in, passing}, else: {:not_in, gone}
  end

  @doc "The constants that the table tells apart, sorted."
  @spec constants(t()) :: [constant()]
  def constants(table), do: Enum.sort(Map.keys(table) -- [:else, :absent])

  @doc "The table with other values after."
  @spec map(t(), ([value()] -> [value()])) :: t()
  def map(table, fun),
    do: Map.new(table, fn {key, values} -> {key, values |> fun.() |> :ordsets.from_list()} end)

  defp split(table, constants) do
    constants
    |> Enum.reduce(table, &Map.put_new(&2, &1, at(table, &1)))
    |> limited()
  end

  defp limited(table) when map_size(table) <= @max_values + 2, do: table

  defp limited(table) do
    {ends, own} = Map.split(table, [:else, :absent])
    Map.update!(ends, :else, &:ordsets.union([&1 | Map.values(own)]))
  end

  defp keys(tables), do: tables |> Enum.flat_map(&Map.keys/1) |> Enum.uniq()
end
