# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.SavesTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  alias SdmapReach.Saves
  alias SdmapSdk.{Element, Link}
  alias SdmapTest.CallCount

  @object %{"parameter" => 0}

  defp method(name), do: Element.new("function", "s", "x.C##{name}()V", name: name)

  defp write(from, operations) do
    Link.new("writes", from, "orders", %{
      "operations" => operations,
      "lifecycle" => [%{"entity" => "x.Order", "events" => ["persist", "update"]}]
    })
  end

  defp either,
    do: for(o <- ~w(create update), do: %{"operation" => o, "object" => @object, "if_unset" => o})

  defp saves(from, to, saves), do: Link.new("calls", from, to, %{"saves" => saves})

  test "a call that creates only has the operation and the event of that" do
    link = write("save", either())

    for {saves, event} <- [{"create", "persist"}, {"update", "update"}] do
      %{attributes: a} = Saves.at(link, saves)
      assert Enum.map(a["operations"], & &1["operation"]) == [saves]
      assert a["lifecycle"] == [%{"entity" => "x.Order", "events" => [event]}]
    end
  end

  test "other operations stay, and so does an access that does not say what it stores" do
    delete = %{"operation" => "delete", "object" => @object}
    %{attributes: a} = Saves.at(write("save", [delete | either()]), "update")
    assert Enum.map(a["operations"], & &1["operation"]) == ["delete", "update"]

    for operations <- [
          [%{"operation" => "create"}, %{"operation" => "update"}],
          # Of two objects, one may be new and the other not.
          [hd(either()), %{List.last(either()) | "object" => %{"parameter" => 1}}]
        ] do
      link = write("save", operations)
      assert Saves.at(link, "create") == link
    end

    link = Link.new("reads", "save", "orders", %{})
    assert Saves.at(link, "create") == link
  end

  test "each way of saving has a function of its own, which the calls lead to" do
    [new, change, any, save] = elements = Enum.map(~w(new change any save), &method/1)

    links = [
      saves(new.id, save.id, "create"),
      saves(change.id, save.id, "update"),
      Link.new("calls", any.id, save.id, %{}),
      write(save.id, either()),
      Link.new("intercepts", any.id, save.id),
      Link.new("exposes", new.id, "entry", %{"calls" => %{new.id => [save.id, "other"]}})
    ]

    {all, apart, stands_for} = Saves.apart(elements, links)
    assert Map.values(stands_for) == [save.id, save.id]
    assert {^elements, own} = Enum.split(all, 4)
    assert Enum.sort(Enum.map(own, & &1.id)) == Enum.sort(Map.keys(stands_for))
    for e <- own, do: assert(%{e | id: save.id} == save)

    [to_create, to_update, to_any] = for %{type: "calls", to: to} <- apart, do: to
    assert {stands_for[to_create], stands_for[to_update], to_any} == {save.id, save.id, save.id}
    writes = for %{type: "writes"} = l <- apart, into: %{}, do: {l.from, l}

    assert writes == %{
             save.id => write(save.id, either()),
             to_create => Saves.at(write(to_create, either()), "create"),
             to_update => Saves.at(write(to_update, either()), "update")
           }

    intercepted = for %{type: "intercepts", to: to} <- apart, do: to
    assert intercepted == [save.id, to_create, to_update]
    [entry] = for %{type: "exposes"} = l <- apart, do: l.attributes["calls"]
    assert entry == %{new.id => [to_create, "other"]}
  end

  test "without a call that saves so, nothing changes" do
    links = [write("save", either()), Link.new("calls", "a", "save", %{})]
    assert Saves.apart([method("a")], links) == {[method("a")], links, %{}}
  end

  test "the work grows with the calls" do
    count = fn n ->
      calls = for i <- 1..n, do: saves("c#{i}", "save#{rem(i, 10)}", "create")
      writes = for i <- 0..9, do: write("save#{i}", either())
      CallCount.total([Saves], fn -> Saves.apart([], calls ++ writes) end)
    end

    assert count.(400) <= 2.2 * count.(200)
  end
end
