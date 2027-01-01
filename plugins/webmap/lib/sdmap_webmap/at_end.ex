# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.AtEnd do
  @moduledoc """
  What runs at the end of the transaction that begins with a method, or with a lambda that
  the code gives a template for that: the listeners that wait for it, also of events that
  other methods send in it, however deep.

  The page draws the sequence of each method on its own, so a method has to say what runs at
  its end. Each method is read once (`items/2`), then each gets what runs for those it calls,
  from the senders up (`rows/1`).
  """

  alias SdmapReach.{CalleesFirst, Transaction}

  # As many as a sequence of the page has steps for.
  @most 100

  @typedoc "A method, or a lambda that begins a transaction, with the class it runs for, if that is one below its own."
  @type key :: {String.t(), String.t() | nil}

  @typedoc """
  A listener: when it runs, its element, the contract that it listens to as activities name
  it, what its name has behind it there, and as sequences of the page get it.
  """
  @type row :: %{
          at: :before | :behind,
          id: String.t(),
          contract: String.t(),
          mark: String.t(),
          json: list()
        }

  @typedoc "What the steps of a method do for the end of a transaction, in their order."
  @type item ::
          {:row, Transaction.often(), row()}
          | {:call, Transaction.often(), key()}
          | {:inner, Transaction.often(), key(), Transaction.scope(), [item()]}

  @typedoc """
  How to read steps: the key of a call of a method on an object of a class, if it runs in the
  transaction of its caller, and what a request or a message leads to.
  """
  @type reader :: %{
          call: (String.t(), String.t() | nil -> [key()]),
          sent: ([SdmapSdk.Link.t()] -> [{:row, row()} | {:call, key()}])
        }

  @doc "The items of the `steps` of a method, as `SdmapWebmap.Uml` has them."
  @spec items([term()], reader()) :: [item()]
  def items(steps, reader), do: Enum.flat_map(steps, &item(&1, :once, reader))

  defp item(id, often, reader) when is_binary(id), do: call(id, nil, often, reader)
  defp item({:on, id, class}, often, reader), do: call(id, class, often, reader)

  defp item({:alt, _called, methods}, often, reader) do
    often = one_of(methods, often)
    Enum.flat_map(methods, &call(&1.id, nil, often, reader))
  end

  defp item({:alt, _called, _site, targets}, often, reader) do
    often = one_of(targets, often)
    Enum.flat_map(targets, fn {class, m} -> call(m.id, class && class.id, often, reader) end)
  end

  defp item({:frame, name, [first | rest]}, often, reader) do
    Enum.flat_map([{first, true} | Enum.map(rest, &{&1, false})], fn {{text, steps}, first?} ->
      case part(name, text, first?) do
        # In another thread, and so in none of this one's transactions.
        nil -> []
        how -> Enum.flat_map(steps, &item(&1, both(often, how), reader))
      end
    end)
  end

  defp item({:at_step, _step, _node, steps}, often, reader),
    do: Enum.flat_map(steps, &item(&1, often, reader))

  defp item({:transaction, scope, id, steps}, often, reader),
    do: [{:inner, often, {id, nil}, scope, items(steps, reader)}]

  defp item({:request, links}, often, reader) do
    for sent <- reader.sent.(links), do: Tuple.insert_at(sent, 1, often)
  end

  defp item(_step, _often, _reader), do: []

  defp call(id, class, often, reader),
    do: for(key <- reader.call.(id, class), do: {:call, often, key})

  defp one_of([_, _ | _], often), do: both(often, :sometimes)
  defp one_of(_one, often), do: often

  defp part("par", text, _first?), do: if(text == SdmapUml.Sequence.part(:rest), do: :once)
  defp part("loop", _text, _first?), do: :each
  defp part("critical", _text, true), do: :once
  defp part(_name, _text, _first?), do: :sometimes

  defp both(:each, _how), do: :each
  defp both(_often, :each), do: :each
  defp both(:once, how), do: how
  defp both(often, _how), do: often

  @doc """
  What runs at the end of a transaction that begins with each of the methods, by their
  `items`, each with how often, in the order of the code, those before the commit first. What
  more than one place sends runs for each. Methods with nothing are left out; a list with more
  than #{@most} ends with `:more`.

      iex> row = fn at, name -> {:row, :once, %{at: at, id: name}} end
      iex> items = %{
      ...>   {"outer", nil} => [{:call, :sometimes, {"send", nil}}, row.(:before, "log")],
      ...>   {"send", nil} => [row.(:behind, "mail")],
      ...>   {"read", nil} => []
      ...> }
      iex> SdmapWebmap.AtEnd.rows(items)[{"outer", nil}]
      [once: %{at: :before, id: "log"}, sometimes: %{at: :behind, id: "mail"}]
  """
  @spec rows(%{key() => [item()]}) :: %{key() => [{Transaction.often(), row()} | :more]}
  def rows(items) do
    items = items |> Enum.flat_map(&apart/1) |> Map.new()
    # On an object of a class below its own, a method runs as on any other, if nothing says else.
    here = fn {id, _class} = key -> if is_map_key(items, key), do: key, else: {id, nil} end

    steps =
      Map.new(items, fn {key, list} -> {key, for({:call, _, to} <- list, do: here.(to))} end)

    items
    |> Map.keys()
    |> Enum.sort()
    |> CalleesFirst.order(steps)
    |> Enum.reduce(%{}, fn {keys, round?}, done ->
      group(Enum.sort(keys), round?, done, {items, here})
    end)
    |> Map.new(fn {key, {_size, rows}} -> {key, in_order(rows)} end)
  end

  # A lambda with its own items; for what is round it, a call if it joins a transaction.
  defp apart({key, list}) do
    {list, inner} =
      Enum.flat_map_reduce(list, [], fn
        {:inner, often, to, scope, items}, inner ->
          {if(scope == :joins, do: [{:call, often, to}], else: []), apart({to, items}) ++ inner}

        item, inner ->
          {[item], inner}
      end)

    [{key, list} | inner]
  end

  # Methods that call each other send what any of them does, again and again.
  defp group(keys, round?, done, {items, here}) do
    often = if round?, do: :each, else: :once
    own = for key <- keys, item <- Map.get(items, key, []), do: item

    case Enum.reduce_while(own, {0, []}, &add(&1, &2, often, {done, here})) do
      {0, []} -> done
      rows -> Enum.reduce(keys, done, &Map.put(&2, &1, rows))
    end
  end

  # The rows so far, the last first, with how many these are.
  defp add(_item, {size, rows}, _often, _done) when size > @most,
    do: {:halt, {size, rows}}

  defp add({:row, how, row}, rows, often, _done), do: {:cont, put({both(often, how), row}, rows)}

  defp add({:call, how, to}, {size, rows}, often, {done, here}) do
    {more_size, more} = Map.get(done, here.(to), {0, []})
    often = both(often, how)

    if size == 0 and often == :once do
      {:cont, {more_size, more}}
    else
      add = fn {how, row}, rows -> put({both(often, how), row}, rows) end
      {:cont, more |> Enum.reverse() |> Enum.reduce({size, rows}, add)}
    end
  end

  defp put({how, row}, {size, rows}) do
    if List.keymember?(rows, row, 1),
      do: {size, List.keyreplace(rows, row, 1, {:each, row})},
      else: {size + 1, [{how, row} | rows]}
  end

  defp in_order(rows) do
    {before, behind} = rows |> Enum.reverse() |> Enum.split_with(&match?({_, %{at: :before}}, &1))
    {shown, more} = Enum.split(before ++ behind, @most)
    if more == [], do: shown, else: shown ++ [:more]
  end
end
