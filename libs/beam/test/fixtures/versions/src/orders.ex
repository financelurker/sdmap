# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule Orders do
  @moduledoc false
  use GenServer

  defstruct [:id, total: 0]

  @impl true
  def init(arg), do: {:ok, arg}

  def place(%__MODULE__{total: total} = order, notify) when total > 0 do
    with {:ok, id} <- save(order) do
      notify.(id)
      {:ok, %{order | id: id}}
    end
  end

  def place(_order, _notify), do: {:error, :empty}

  def label(%{"kind" => "gift", "to" => to}), do: "for #{to}"
  def label("--" <> rest), do: rest
  def label(_order), do: nil

  def totals(orders), do: for(%{total: t} <- orders, t > 0, do: t * 2)

  def safe(fun) do
    fun.()
  rescue
    e in ArgumentError -> {:error, e.message}
  end

  defp save(order), do: GenServer.call(__MODULE__, {:save, order})
end

defprotocol Orders.Printable do
  @moduledoc false
  def print(value)
end

defimpl Orders.Printable, for: Orders do
  def print(order), do: order.id
end
