# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.UnsavedTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSpring.Analyzer

  # The writes at the end of a transaction in the callbacks app, by the
  # method of a class: {table, lifecycle events, runs, lines}.
  defp deferred do
    input = callbacks_app()
    {:ok, contribution} = Analyzer.analyze(input)
    elements = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})

    for %{type: "writes", attributes: %{"deferred" => "transaction"} = a} = link <-
          contribution.links,
        into: %{} do
      [%{"events" => events}] = a["lifecycle"]

      {elements[link.from].key |> String.split(".") |> List.last() |> name(),
       {elements[link.to].name, events, a["runs"], a["lines"]}}
    end
  end

  defp name(key), do: key |> String.split("(") |> hd()

  test "a change of a loaded entity is written when the transaction ends" do
    order = &{"orders", ["update"], &2, [&1]}

    assert deferred() == %{
             "ChangeService#setter" => order.(36, nil),
             "ChangeService#loop" => order.(42, nil),
             "ChangeService#lambda$lambda$0" => order.(48, nil),
             "ChangeService#otherBean" => order.(53, nil),
             "ChangeService#loadedElsewhere" => order.(58, nil),
             "ChangeService#branch" => order.(65, nil),
             "ChangeService#lineOf" => {"order_lines", ["update"], nil, [71]},
             "ChangeService#lineAdded" => {"order_lines", ["persist"], "possible", [76]},
             "ChangeService#linesRemoved" => {"order_lines", ["remove"], "possible", [81]},
             "ChangeService#lambda$inTemplate$1" => order.(92, nil),
             "ChangeService#detached" => order.(110, "possible"),
             "ChangeService#sometimes" => order.(115, "possible"),
             "ChangeService#ownTransaction" => order.(160, "possible"),
             "ChangeService#failed" => order.(166, "possible"),
             # The annotation is at the class.
             "DeskService#close" => order.(20, nil),
             "DeskService#reopen" => order.(24, nil)
           }
  end

  test "a change after `persist` joins its write, which is not only a deferred one" do
    input = callbacks_app()
    {:ok, contribution} = Analyzer.analyze(input)
    ids = Map.new(input.elements ++ contribution.elements, &{&1.key, &1.id})
    from = ids["io.sdmap.cb.ChangeService#persisted()V"]

    assert [%{"lines" => [87, 88], "lifecycle" => [%{"events" => ["persist", "update"]}]} = a] =
             for(
               %{type: "writes", from: ^from, to: to, attributes: a} <- contribution.links,
               a["lines"] != [87],
               to != nil,
               do: a
             )

    refute a["deferred"]
  end
end
