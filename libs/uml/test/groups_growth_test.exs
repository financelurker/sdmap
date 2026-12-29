# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapUml.Layout.GroupsGrowthTest do
  use ExUnit.Case, async: false

  alias SdmapUml.Layout.Groups

  # `n` behaviours, each with a contract of its own and one that it shares
  # with the next, and one that every tenth behaviour uses.
  defp input(n) do
    contract = fn name, users ->
      use = %SdmapUml.Use{element: name, name: name, side: :out}
      %{use: use, users: users, at: 100 * hd(users), slot: 78}
    end

    contracts =
      for i <- 0..(n - 1),
          {name, users} <- [{"own#{i}", [i]}, {"two#{i}", [i, i + 1]}],
          do: contract.(name, users)

    opts = %{
      x: 500,
      top: 100,
      room: 100 * n,
      names: for(i <- 0..n, do: "op#{i}"),
      ports: for(i <- 0..n, do: 150 + 100 * i),
      many: 6,
      contract_w: 390,
      pad: 12,
      line_height: 26
    }

    {contracts ++ [contract.("tenth", Enum.to_list(0..n//10))], opts}
  end

  test "placing the frames grows linearly with contracts and behaviours" do
    [one, two] =
      for n <- [200, 400] do
        {contracts, opts} = input(n)
        modules = [Groups, Enum, MapSet, Range]
        SdmapTest.CallCount.total(modules, fn -> Groups.place(contracts, opts) end)
      end

    assert two <= 2.2 * one, "#{one} calls for 200 behaviours, #{two} for 400"
  end
end
