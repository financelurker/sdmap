# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapBeam.SourceGrowthTest do
  use ExUnit.Case, async: false

  alias SdmapBeam.Source
  alias SdmapTest.CallCount

  @modules [Source, Source.ElixirFile, Source.ElixirType, Source.ErlangFile] ++
             [Source.ErlangType, Source.ErlangTokens, Enum, :lists, :maps]

  defp grows(path, text) do
    count = fn n ->
      text = text.(n)
      CallCount.total(@modules, fn -> {:ok, [_], []} = Source.read(path, text) end)
    end

    assert count.(400) < 2.2 * count.(200)
  end

  test "reads Elixir in a time that grows with the file" do
    grows("shop.ex", fn n ->
      body =
        Enum.map_join(1..n, "\n", fn i ->
          """
          alias Shop.Area#{i}.Order
          if x do
            @doc "Does #{i}."
            @spec f#{i}(a, Order.t()) :: a when a: term()
            def f#{i}(a, %{} = order), do: {a, order}
          end
          """
        end)

      "defmodule Shop do\n#{body}\nend"
    end)
  end

  test "reads Erlang in a time that grows with the file" do
    grows("shop.erl", fn n ->
      "-module(shop).\n" <>
        Enum.map_join(1..n, "\n", fn i ->
          """
          -export([f#{i}/2]).
          %% @doc Does #{i}.
          -spec f#{i}(A, shop:t()) -> A when A :: term().
          f#{i}(A, {B, _}) -> case A of 1 -> B; _ -> A end;
          f#{i}(A, Order) -> {A, Order}.
          """
        end)
    end)
  end
end
