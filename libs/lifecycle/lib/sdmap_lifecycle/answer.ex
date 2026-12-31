# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Answer do
  @moduledoc """
  Values that tell what another value is, whatever way the code takes to say so: a
  method `isPaid()`, the number of a constant, or the constant for a number.

      {:answer, [
        {{:constant, "1"}, [{status, {:in, [PAID]}}]},
        {{:constant, "0"}, [{status, {:not_in, [PAID]}}]}
      ]}

  is `1`, which is true, only if the `status` is `PAID`. Who tests the answer tests the
  status. Each entry is a value that it may be, with what holds then; together they are all of them.
  What an entry does not say is not known, so it does not tell that the value is this one
  if what holds then holds. `:cut` in place of a value says that a bound left out more.
  """

  alias SdmapLifecycle.{Model, State, Table, Value}

  # Past these, a value counts as unknown.
  @max_entries 64
  @max_asked 256
  @null {:constant, "null"}

  @type asked :: [{Value.t(), Table.test()}]
  @type entry :: {Value.t(), asked()}

  @doc "The value for these entries, once `here` has turned each value into what it is here."
  @spec new([entry()], (Value.t() -> Value.t())) :: Value.t()
  def new(entries, here \\ & &1) do
    entries =
      for {value, asked} <- entries,
          asked = here(asked, here),
          uniq: true,
          do: {here.(value), asked}

    case Enum.uniq_by(entries, &elem(&1, 0)) do
      [{value, _}] ->
        value

      [_, _ | _] when length(entries) <= @max_entries ->
        if size(entries, 0) <= @max_asked, do: {:answer, entries}, else: :unknown

      _ ->
        :unknown
    end
  end

  # What is still asked, or nil if it does not hold.
  defp here(asked, here) do
    Enum.reduce_while(asked, [], fn {value, test}, left ->
      value = here.(value)

      case holds?(value, test) do
        true -> {:cont, left}
        false -> {:halt, nil}
        nil when value == :unknown -> {:cont, left}
        nil -> {:cont, [{value, test} | left]}
      end
    end)
  end

  defp size(entries, sum) do
    Enum.reduce_while(entries, sum, fn {_, asked}, sum ->
      sum =
        Enum.reduce(asked, sum, fn
          {{:answer, entries}, _}, sum -> size(entries, sum + 1)
          _, sum -> sum + 1
        end)

      if sum > @max_asked, do: {:halt, sum}, else: {:cont, sum}
    end)
  end

  @doc """
  Whether a value is one of those that a test names, or nil if that is not known: a
  constant that stands for a number may be that number.
  """
  @spec holds?(Value.t(), Table.test()) :: boolean() | nil
  def holds?({kind, _} = constant, {how, constants}) when kind in [:static, :constant] do
    other? = fn {of, _} = other -> of == kind or @null in [constant, other] end

    cond do
      constant in constants -> how == :in
      Enum.all?(constants, other?) -> how == :not_in
      true -> nil
    end
  end

  def holds?(_value, _test), do: nil

  @doc "The ways on which the answer passes a test: what is asked on each."
  @spec ways([entry()], Table.test()) :: [asked()]
  def ways(entries, test) do
    for {value, asked} <- entries, holds?(value, test) != false, uniq: true do
      if holds?(value, test), do: asked, else: [{value, test} | asked]
    end
    |> Enum.group_by(fn
      [{value, {:in, _}}] -> value
      asked -> {:own, asked}
    end)
    |> Enum.map(fn
      {{:own, asked}, _} ->
        asked

      {value, ways} ->
        [{value, {:in, for([{_, {_, constants}}] <- ways, c <- constants, uniq: true, do: c)}}]
    end)
  end

  @doc "What a `return` or call gives, by the `by_way` of the specification."
  @spec by_way([map()], (map() | nil -> Value.t()), Model.t()) :: Value.t()
  def by_way(ways, read, model) do
    for %{"value" => value, "when" => tests} = way <- ways,
        cut = if(way["cut"], do: [{:cut, {:not_in, []}}], else: []),
        {value, tests} <- each(value, tests, model) do
      asked =
        for test <- tests, asked = asked(test, read), do: {read.(test["tests"]), asked}

      {read.(value), cut ++ asked}
    end
    |> new()
  end

  # Once for each constant that the value stands for.
  defp each(%{"each" => class}, tests, model) do
    case constants(class, model) do
      nil ->
        [{nil, []}]

      constants ->
        for {constant, _} <- constants,
            do: {%{"static" => constant}, tests |> put(class, constant) |> all(model)}
    end
  end

  defp each(value, tests, model), do: [{value, all(tests, model)}]

  defp put(%{"each" => class}, class, constant), do: %{"static" => constant}

  defp put(%{} = of, class, constant),
    do: Map.new(of, fn {k, v} -> {k, put(v, class, constant)} end)

  defp put(of, class, constant) when is_list(of), do: Enum.map(of, &put(&1, class, constant))
  defp put(value, _class, _constant), do: value

  defp all(tests, model) do
    for test <- tests do
      Map.new(test, fn
        {"tests", value} -> {"tests", value}
        {how, answers} -> {how, Enum.flat_map(answers, &all_of(&1, model))}
      end)
    end
  end

  defp all_of(%{"of" => %{"each" => class}} = value, model) do
    case constants(class, model) do
      nil -> [nil]
      constants -> for {constant, _} <- constants, do: put(value, class, constant)
    end
  end

  defp all_of(value, _model), do: [value]

  @doc """
  Which values a test of the specification asks for, or nil if it says nothing: to be one
  of some says nothing if one of these is not known, not to be one of them still does.
  """
  @spec asked(map(), (map() | nil -> Value.t())) :: Table.test() | nil
  def asked(%{"in" => answers}, read) do
    constants = Enum.map(answers, read)
    if Enum.all?(constants, &constant?/1), do: {:in, constants}
  end

  def asked(%{"not_in" => answers}, read) do
    case answers |> Enum.map(read) |> Enum.filter(&constant?/1) do
      [] -> nil
      constants -> {:not_in, constants}
    end
  end

  defp constant?({kind, _}), do: kind in [:static, :constant]
  defp constant?(_value), do: false

  @doc """
  What a field of a constant holds, or a method without parameters gives, by which constant
  of the class `of` is: the number in `status.code`, where that is known.
  """
  @spec held(String.t(), String.t(), Value.t(), Model.t()) :: Value.t()
  def held(class, name, of, model) do
    value = &Value.read(&1[name], %{}, class, model)

    case {of, model.held[class]} do
      {{:static, constant}, %{} = constants} when is_map_key(constants, constant) ->
        value.(constants[constant])

      _ ->
        new(
          for {constant, holds} <- constants(class, model) || [],
              do: {value.(holds), [{of, {:in, [{:static, constant}]}}]}
        )
    end
  end

  # What the constants of a class hold, if the map has them and one of so many tells something.
  defp constants(class, %{held: held}) do
    case held do
      %{^class => constants} when map_size(constants) <= @max_entries -> Enum.sort(constants)
      _ -> nil
    end
  end

  @doc "What holds of parameters and fields where the code got to this state."
  @spec reached(State.t()) :: asked()
  def reached(state) do
    given =
      for {i, table} <- state.arguments,
          do: {if(i == :this, do: {:obj, :this}, else: {:param, i}), table}

    fields =
      for {{object, {_, _} = field}, {table, 0, _}} <- state.memory,
          object == :this or match?({:param, _}, object),
          do: {{:field, object, field, 0}, table}

    for {value, table} <- given ++ fields,
        test = Table.passes(table),
        test != {:not_in, []},
        do: {value, test}
  end
end
