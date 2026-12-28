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

  # A name without its parameters.
  defp bare("(" <> _ = name), do: name
  defp bare(name), do: name |> String.split("(", parts: 2) |> hd()
end
