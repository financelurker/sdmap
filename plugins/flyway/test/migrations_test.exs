# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFlyway.MigrationsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapFlyway.Migrations

  doctest SdmapFlyway.Migrations

  defp parsed(paths), do: for(p <- paths, {:ok, m} <- [Migrations.parse(p)], do: m)

  @ordered ~w(V1__a.sql V1.1__b.sql V1_9__c.sql V1.10__d.sql V2__e.sql V10__f.sql R__a_view.sql R__b_view.sql)

  test "sorts versions as numbers and repeatable migrations last" do
    assert @ordered |> Enum.reverse() |> parsed() |> Migrations.sort() |> Enum.map(& &1.path) ==
             @ordered
  end

  test "trailing zero parts do not count" do
    assert Migrations.normalize([1, 0, 0]) == [1]
    assert Migrations.normalize([1, 0, 2]) == [1, 0, 2]
  end

  test "names that are not migrations are ignored" do
    for name <- ~w(V1_init.sql U1__undo.sql B1__base.sql V1__x.txt notes.sql) do
      assert Migrations.parse("db/migration/" <> name) == :ignore
    end
  end

  property "the order does not depend on the order of the files" do
    check all(paths <- StreamData.constant(@ordered) |> StreamData.map(&Enum.shuffle/1)) do
      assert paths |> parsed() |> Migrations.sort() |> Enum.map(& &1.path) == @ordered
    end
  end
end
