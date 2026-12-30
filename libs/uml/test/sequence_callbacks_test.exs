# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.SequenceCallbacksTest do
  use ExUnit.Case, async: true

  import SdmapUml.TestHelper

  alias SdmapSdk.{Aspect, Link}
  alias SdmapUml.{Aspects, Sequence}

  # POST /orders reaches Controller.handle, which calls Repo.save and
  # Repo.closeAll. save writes the table orders, which the entity Order
  # maps, through the life of an Order (`events`); closeAll writes
  # it in bulk. Listener.check runs before an Order is persisted,
  # Listener.created after it (and calls Log.write), Listener.removing
  # before one is removed, and Envers after it is persisted.
  defp shop(events \\ ["persist"]) do
    artifact = element("artifact", "app.jar", name: "app")
    pkg = element("namespace", "p", parent: artifact.id)
    class = fn name -> element("unit", "p." <> name, name: name, parent: pkg.id) end

    [controller, repo, order, listener, log] =
      Enum.map(~w(Controller Repo Order Listener Log), class)

    m = fn class, name ->
      element("function", "#{class.key}##{name}()", name: "#{name}()", parent: class.id)
    end

    handle = m.(controller, "handle")
    save = m.(repo, "save")
    close_all = m.(repo, "closeAll")
    check = m.(listener, "check")
    created = m.(listener, "created")
    removing = m.(listener, "removing")
    write = m.(log, "write")

    orders =
      element("dataset", "sql app orders",
        name: "orders",
        parent: artifact.id,
        attributes: %{"contract" => %{"technology" => "sql"}}
      )

    endpoint =
      element("operation", "http - POST /orders", name: "POST /orders", parent: artifact.id)

    framework =
      Aspect.framework_interceptors(
        artifact,
        [%{framework: "hibernate_envers", concern: "audit", name: "Envers", mechanism: nil}],
        %{}
      )

    callback = fn from, phase, event, order ->
      Aspect.intercepts(from, order.id,
        phase: phase,
        mechanism: "callback",
        binding: "registration",
        event: event
      )
    end

    lifecycle = [%{"entity" => "p.Order", "events" => events}]

    links = [
      Link.new("exposes", handle.id, endpoint.id),
      Link.new("calls", handle.id, save.id, %{"order" => 0}),
      Link.new("calls", handle.id, close_all.id, %{"order" => 1}),
      Link.new("calls", created.id, write.id, %{"order" => 0}),
      Link.new("maps", order.id, orders.id),
      Link.new("writes", save.id, orders.id, %{"lifecycle" => lifecycle}),
      Link.new("writes", close_all.id, orders.id),
      callback.(check.id, "before", "persist", order),
      callback.(created.id, "after_returning", "persist", order),
      callback.(removing.id, "before", "remove", order),
      callback.(
        Aspect.id(artifact, "hibernate_envers", "audit"),
        "after_returning",
        "persist",
        order
      )
    ]

    elements =
      [artifact, pkg, controller, repo, order, listener, log, orders, endpoint] ++
        [handle, save, close_all, check, created, removing, write | framework]

    {elements, links, save}
  end

  defp body(elements, links, depth) do
    by_id = Map.new(elements, &{&1.id, &1})
    [entry] = Sequence.entry_points(elements, links)

    entry
    |> Sequence.mermaid(
      depth,
      by_id,
      Sequence.calls(links),
      %{},
      %{},
      %{},
      Sequence.aspects(elements, links)
    )
    |> String.split("\n", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.drop_while(&(not String.starts_with?(&1, "participant")))
  end

  test "the callbacks of an access are steps round the call, with what they call" do
    {elements, links, _save} = shop()

    assert body(elements, links, 2) == [
             "participant p0 as POST /orders",
             "participant p1 as Controller",
             "participant p2 as Listener",
             "participant p3 as Repo",
             "participant p4 as Log",
             "p0->>p1: handle#40;#41;",
             "p1->>p2: «callback» check#40;#41; #183; on persist",
             "Note over p1,p3: also: Envers #40;on persist#41; #183; order not known among 2",
             "p1->>p3: save#40;#41;",
             "p1->>p2: «callback» created#40;#41; #183; on persist",
             "p2->>p4: write#40;#41;",
             "p1->>p3: closeAll#40;#41;"
           ]
  end

  test "callbacks are given by method, alike for any order of links" do
    {elements, links, save} = shop()
    by_id = Map.new(elements, &{&1.id, &1})
    callbacks = Aspects.callbacks(by_id, links)
    assert callbacks == Aspects.callbacks(by_id, Enum.reverse(links))
    assert Map.keys(callbacks) == [save.id]

    {steps, also} = Aspects.placed([], callbacks[save.id])
    assert also == "also: Envers (on persist) · order not known among 2"

    assert for(s <- steps, do: {s.label, s.kind, s.side, Aspects.note(s)}) == [
             {"Listener.check", "callbacks", :before, "on persist"},
             {"Listener.created", "callbacks", :after, "on persist"}
           ]

    assert Aspects.callbacks(by_id, Enum.reject(links, &(&1.type == "maps"))) == %{}
  end

  test "the callbacks of an access run with the method that accesses" do
    {elements, links, save} = shop()
    by_id = Map.new(elements, &{&1.id, &1})
    callbacks = Aspects.callbacks(by_id, links)
    runs = SdmapUml.Effects.runs(links, by_id, %{}, callbacks, %{})

    assert [{from, %{type: "writes"}, "check()"}, {from, _, "created()"}, {from, _, "Envers"}] =
             for({m, link, {code, _}} <- runs.callbacks, do: {m, link, by_id[code].name})

    assert from == save.id
    codes = for {_method, _link, code} <- runs.callbacks, do: code
    assert Enum.map(codes, &elem(&1, 1)) == [:always, :always, :always]
    assert runs.runs_for == Map.new(codes, fn {id, r} -> {id, [{save.id, ["p.Order"], r}]} end)
    assert %{steps: [], sides: sides} = runs
    assert sides == %{}

    # Where the code accesses only under a condition, they run so too.
    access = Enum.find(links, &(&1.from == save.id and &1.type == "writes"))
    conditional = %{{"writes", save.id, access.to} => true}
    runs = SdmapUml.Effects.runs(links, by_id, %{}, callbacks, conditional)

    assert for({_, [{method, _, runs}]} <- runs.runs_for, do: {method, runs}) ==
             List.duplicate({save.id, :conditional}, 3)
  end

  test "which of several steps of a method makes which event is not known" do
    {elements, links, save} = shop(["persist", "remove"])
    by_id = Map.new(elements, &{&1.id, &1})

    marked = fn nodes ->
      links =
        for l <- links do
          if l.from == save.id and l.type == "writes",
            do: %{l | attributes: Map.put(l.attributes, "nodes", nodes)},
            else: l
        end

      [%{before: before}] = Aspects.callbacks(by_id, links)[save.id]
      Enum.map(before, & &1.label)
    end

    assert marked.([1]) == ["Listener.removing", "Listener.check"]
    assert marked.([1, 2]) == ["Listener.removing (possible)", "Listener.check (possible)"]
  end

  test "of two callbacks, one at a create and one at an update, one runs" do
    {elements, links, save} = shop(["persist", "update"])
    by_id = Map.new(elements, &{&1.id, &1})
    either = %{"object" => %{"parameter" => 0}}
    operations = for o <- ~w(create update), do: Map.put(either, "operation", o)
    by_name = &Enum.find(elements, fn e -> e.name == &1 end).id

    placed = fn operations, kept ->
      links =
        for l <- links, l.type != "intercepts" or l.from in Enum.map(kept, by_name) do
          cond do
            l.from == save.id and operations != nil ->
              %{l | attributes: Map.put(l.attributes, "operations", operations)}

            l.from == by_name.("removing()") ->
              %{l | attributes: Map.put(l.attributes, "event", "update")}

            true ->
              l
          end
        end

      {steps, _also} = Aspects.placed([], Aspects.callbacks(by_id, links)[save.id])
      for s <- steps, do: {s.label, Aspects.note(s), Aspects.reached(s)}
    end

    assert placed.(operations, ["check()", "removing()"]) == [
             {"Listener.removing", "on update · one of 2", :possible},
             {"Listener.check", "on persist · one of 2", :possible}
           ]

    # Of several objects, some may be new and others not.
    assert placed.(nil, ["check()", "removing()"]) == [
             {"Listener.removing (possible)", "on update", :possible},
             {"Listener.check (possible)", "on persist", :possible}
           ]

    # Two run at the create, or one at the update.
    assert placed.(operations, ["check()", "created()", "removing()"]) == [
             {"Listener.removing (possible)", "on update", :possible},
             {"Listener.check (possible)", "on persist", :possible},
             {"Listener.created (possible)", "on persist", :possible}
           ]
  end

  test "a call that only creates has the callbacks of a create, for sure" do
    {elements, links, save} = shop(["persist", "update"])
    by_id = Map.new(elements, &{&1.id, &1})
    by_name = &Enum.find(elements, fn e -> e.name == &1 end).id
    handle = by_name.("handle()")

    links = fn saves ->
      for l <- links do
        cond do
          l.from == save.id ->
            operations =
              for o <- ~w(create update),
                  do: %{"operation" => o, "object" => %{"parameter" => 0}}

            %{l | attributes: Map.put(l.attributes, "operations", operations)}

          l.from == by_name.("removing()") ->
            %{l | attributes: Map.put(l.attributes, "event", "update")}

          l.to == save.id and saves != nil ->
            %{l | attributes: Map.put(l.attributes, "saves", saves)}

          true ->
            l
        end
      end
    end

    callbacks = &for "p1->>p2: «callback» " <> text <- body(elements, links.(&1), 1), do: text
    on = fn name, event -> name <> "#40;#41; #183; on " <> event end

    assert callbacks.("create") == [on.("check", "persist"), on.("created", "persist")]
    assert callbacks.("update") == [on.("removing", "update")]
    assert length(callbacks.(nil)) == 3

    # In a transaction that only reads they may not run, also those at a step.
    for nodes <- [[], [1]] do
      reading =
        for l <- links.("create") do
          case l do
            %{type: "writes"} -> put_in(l.attributes["nodes"], nodes)
            %{to: to} when to == save.id -> put_in(l.attributes["persists"], "possible")
            _ -> l
          end
        end

      assert [%{before: before, after: later, nodes: ^nodes}] =
               by_id |> Aspects.callbacks(reading) |> Aspects.at_call(by_id[handle], save.id)

      assert Enum.all?(before ++ later, &(&1.runs == :possible))
    end

    # What the method runs elsewhere stays open, and only the call tells.
    of = Aspects.callbacks(by_id, links.("update"))
    assert of[save.id] == Aspects.callbacks(by_id, links.(nil))[save.id]

    assert [%{before: [%{label: "Listener.removing"}]}] =
             Aspects.at_call(of, by_id[handle], save.id)

    assert Aspects.at_call(of, nil, save.id) == of[save.id]
  end

  test "a dispatched call that nothing in the map implements has its callbacks too" do
    {elements, links, save} = shop()
    handle = Enum.find(elements, &(&1.name == "handle()"))
    by_id = Map.new(elements, &{&1.id, &1})
    [entry] = Sequence.entry_points(elements, links)

    text =
      Sequence.mermaid(
        entry,
        2,
        by_id,
        Sequence.calls(links),
        %{},
        %{{handle.id, save.id} => []},
        %{},
        Sequence.aspects(elements, links)
      )

    assert text =~
             "  p1->>p2: «callback» check#40;#41; #183; on persist\n" <>
               "  Note over p1: also: Envers #40;on persist#41; #183; order not known among 2\n" <>
               "  alt Repo.save()\n" <>
               "  Note over p1: no implementation in the map\n" <>
               "  end\n" <>
               "  p1->>p2: «callback» created#40;#41; #183; on persist\n"
  end
end
