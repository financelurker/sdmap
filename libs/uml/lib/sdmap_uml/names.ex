# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Names do
  @moduledoc """
  Names as short as they can be while they tell the items of one answer,
  list or diagram apart: `Order.pay`, and `shop.Order.pay` only where another
  class `Order` with a method `pay` stands beside it.

  The page of the web map has the same rule (`naming` in `uml-list.js`); a
  test of `plugins/webmap` runs both on the same cases.
  """

  @doc """
  What each of `items` is called among them. `names` gives the names of an
  item from the shortest to the whole one: the first that only it has is
  used unless it is empty, else the last. Parameters do not count, so that `get(id)` and
  `get(name)` of two classes are told apart, but not those of one class.

      iex> items = [["pay()", "Order.pay()"], ["pay()", "Cart.pay()"], ["add()", "Cart.add()"]]
      iex> name = SdmapUml.Names.naming(items, & &1)
      iex> Enum.map(items, name)
      ["Order.pay()", "Cart.pay()", "add()"]
  """
  @spec naming(Enumerable.t(item), (item -> [String.t(), ...])) :: (item -> String.t())
        when item: term()
  def naming(items, names) do
    # The whole name of the item that has a name, nil if several have it.
    whole =
      for item <- items,
          all = item |> names.() |> Enum.map(&bare/1),
          last = List.last(all),
          name <- all,
          reduce: %{} do
        whole -> Map.update(whole, name, last, &if(&1 == last, do: last))
      end

    fn item ->
      all = names.(item)
      Enum.find(all, List.last(all), &(&1 != "" and whole[bare(&1)] != nil))
    end
  end

  @doc """
  The `items`, those that share their first name with another one renamed
  (`rename`) to what they are called among all of them (see `naming/2`).

      iex> SdmapUml.Names.apart([{"Tax", "a.Tax"}, {"Tax", "b.Tax"}, {"Fee", "b.Fee"}],
      ...>   &Tuple.to_list/1, fn item, name -> put_elem(item, 0, name) end)
      [{"a.Tax", "a.Tax"}, {"b.Tax", "b.Tax"}, {"Fee", "b.Fee"}]
  """
  @spec apart([item], (item -> [String.t(), ...]), (item, String.t() -> item)) :: [item]
        when item: term()
  def apart(items, names, rename) do
    count = Enum.frequencies_by(items, &hd(names.(&1)))
    shared? = &(count[hd(names.(&1))] > 1)

    if map_size(count) == length(items) do
      items
    else
      name = naming(items, names)
      Enum.map(items, &if(shared?.(&1), do: rename.(&1, name.(&1)), else: &1))
    end
  end

  @doc """
  The names of a class or component for `naming/2`: `Line`, `Order$Line`,
  `shop.Order$Line` and, for the same class of two artifacts, with its source.
  """
  @spec of_class(SdmapSdk.Element.t()) :: [String.t(), ...]
  def of_class(class) do
    short = class.key |> String.split(".") |> List.last()
    nested = if String.ends_with?(short, class.name), do: [short], else: []
    [class.name | nested] ++ [class.key, "#{class.source}: #{class.key}"]
  end

  # A name without its parameters.
  defp bare("(" <> _ = name), do: name
  defp bare(name), do: name |> String.split("(", parts: 2) |> hd()
end
