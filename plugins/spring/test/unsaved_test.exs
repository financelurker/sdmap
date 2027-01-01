# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.UnsavedTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{Analyzer, Data, Lifecycle}

  Code.require_file("../../../spec/test/support/dead_step.ex", __DIR__)

  # The writes at the end of a transaction in the callbacks app, by the
  # method of a class: {table, lifecycle events, runs, lines}.
  defp deferred(input \\ callbacks_app()) do
    {:ok, contribution} = Analyzer.analyze(input)
    elements = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})

    # Those of join and collection tables have no lifecycle.
    for %{type: "writes", attributes: %{"deferred" => "transaction", "lifecycle" => l} = a} = link <-
          contribution.links,
        into: %{} do
      [%{"events" => events}] = l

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
             # Outside of a transaction, but one begins behind the change.
             "DeskController#savedDeeper" => order.(33, "possible"),
             # One of the two is made by a method that it calls.
             "DeskController#savedLater" => {"orders", ["update"], "possible", [26, 27]},
             # Changed by called methods, and stored by the first caller that
             # begins a transaction behind them.
             "DeskController#callerSaves" => order.(64, "possible"),
             "DeskController#callerSavesEach" => {"orders", ["update"], "possible", [70, 73]},
             "DeskController#changeAndSave" => order.(104, "possible"),
             # The annotation is at the class.
             "DeskService#close" => order.(20, nil),
             "DeskService#reopen" => order.(24, nil)
           }
  end

  test "a step that never runs changes nothing of what follows it" do
    input = callbacks_app()
    assert deferred(%{input | elements: SdmapTest.DeadStep.insert(input.elements)}) == deferred()
  end

  test "a request keeps no changed entities where the configuration says so" do
    in_requests = fn input ->
      for {"DeskController#" <> method, _} <- deferred(input), do: method
    end

    input = callbacks_app()
    expected = ~w(callerSaves callerSavesEach changeAndSave savedDeeper savedLater)
    assert in_requests.(input) == expected

    configured = fn text ->
      {:ok, jar} = input.read.("app", "artifact")
      {:ok, files} = :zip.unzip(jar, [:memory])
      file = {~c"BOOT-INF/classes/application.properties", "spring.jpa.open-in-view=#{text}"}
      {:ok, {_, jar}} = :zip.create(~c"app.jar", [file | files], [:memory])
      in_requests.(%{input | read: fn "app", "artifact" -> {:ok, jar} end})
    end

    assert configured.("false") == []
    assert configured.("true") == expected
  end

  test "a change after `persist` joins its write, which is not only a deferred one" do
    input = callbacks_app()
    {:ok, contribution} = Analyzer.analyze(input)
    ids = Map.new(input.elements ++ contribution.elements, &{&1.key, &1.id})
    from = ids["io.sdmap.cb.ChangeService#persisted()V"]

    both = ["persist", "update"]

    # The object is stored and then changed, on every way: both happen.
    assert [%{"lines" => [87, 88], "lifecycle" => [%{"events" => ^both, "surely" => ^both}]} = a] =
             for(
               %{type: "writes", from: ^from, to: to, attributes: a} <- contribution.links,
               a["lines"] != [87],
               to != nil,
               do: a
             )

    refute a["deferred"]
  end

  test "an element that leaves a collection deletes what its cascades remove" do
    order = %{"field" => "order", "target" => "io.sdmap.cb.Order", "cascade" => ["ALL"]}

    back = fn e ->
      if e.key == "io.sdmap.cb.OrderLine",
        do: put_in(e.attributes["jpa"]["associations"], [order]),
        else: e
    end

    deleted = fn input ->
      {:ok, contribution} = Analyzer.analyze(input)
      elements = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})

      for %{type: "writes", attributes: %{"lines" => [81]} = a} = l <- contribution.links,
          elements[l.from].key =~ "ChangeService#linesRemoved",
          into: %{},
          do: {elements[l.to].name, {a["operations"], a["runs"], a["deferred"]}}
    end

    delete = {[%{"operation" => "delete"}], "possible", "transaction"}
    input = callbacks_app()
    assert deleted.(input) == %{"order_lines" => delete}

    circle = %{input | elements: Enum.map(input.elements, back)}
    assert deleted.(circle) == %{"order_lines" => delete, "orders" => delete}
  end

  test "a call that needs what an association holds loads it, and so does a removal" do
    input = callbacks_app()
    {:ok, contribution} = Analyzer.analyze(input)
    elements = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})

    # {kind, table, what it is reached by, whether possible, lines}, but for the object itself.
    found =
      for %{type: type, attributes: a} = l <- contribution.links,
          type in ["reads", "writes"],
          "io.sdmap.cb.LoadingService#" <> method <- [elements[l.from].key],
          a["runs"] == "possible" do
        via = for %{"path" => path} <- a["via"] || [], do: path
        {name(method), {type, elements[l.to].name, via, a["lines"]}}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {method, found} -> {method, Enum.sort(found)} end)

    lines = &[{"reads", "order_lines", ["lines"], [&1]}]
    last = &[{"reads", "orders", ["last"], [&1]}]
    removed = &(lines.(&1) ++ [{"writes", "order_lines", [], [&1]}])

    assert found == %{
             "lines" => lines.(28),
             # Not where the lines are there already.
             "linesTwice" => lines.(34),
             "tagged" => [{"reads", "customer_tags", ["tags"], [41]}],
             "lastStatus" => last.(45),
             "handedOn" => last.(54),
             "mapped" => last.(58),
             # Nothing is loaded for a new object.
             "created" => [{"writes", "order_lines", [], [65]}],
             "removed" => removed.(70),
             "removedByQuery" => removed.(74),
             "removedAtOnce" => [{"writes", "customer_tags", [], [84]}],
             "referred" => [{"reads", "orders", [], [88]}]
           }
  end

  test "a change joined to a write leaves what that may leave out possible" do
    method = Element.new("function", "s", "x.C#m()V")
    # persist(new E()); if (x) remove(e);
    done = [%{"operation" => "create"}, %{"operation" => "delete", "runs" => "possible"}]
    link = Link.new("writes", method.id, "t", %{"operations" => done, "nodes" => [1, 2]})
    changed = %{"operations" => [%{"operation" => "update"}], "nodes" => [1]}

    assert [%{attributes: %{"operations" => operations}}] =
             Data.join([link], [{"writes", method, "t", changed}])

    assert %{"operation" => "delete", "runs" => "possible"} in operations
    refute %{"operation" => "delete"} in operations
  end

  test "a change is only possible where the code may roll the transaction back" do
    input = callbacks_app()
    undo = "org.springframework.transaction.TransactionStatus#setRollbackOnly()V"

    # Between the start of the method and its first step.
    rolled_back = fn %{"nodes" => nodes, "edges" => edges} = flow ->
      at = length(nodes)
      steps = [%{"from" => 0, "to" => at}, %{"from" => at, "to" => 1}]
      nodes = nodes ++ [%{"kind" => "call", "method" => undo}]
      %{flow | "nodes" => nodes, "edges" => edges ++ steps}
    end

    elements =
      for e <- input.elements do
        if e.type == "function" and String.contains?(e.key, "ChangeService#setter("),
          do: update_in(e.attributes["control_flow"], rolled_back),
          else: e
      end

    assert %{"ChangeService#setter" => {"orders", ["update"], nil, _}} = deferred(input)

    assert %{"ChangeService#setter" => {"orders", ["update"], "possible", _}} =
             deferred(%{input | elements: elements})
  end

  test "of several accesses, only what happens on every way is sure" do
    node = fn kind -> %{"kind" => kind} end
    edges = &for [from, to] <- &1, do: %{"from" => from, "to" => to}
    nodes = [node.("initial"), node.("call"), node.("call"), node.("return"), node.("final")]

    surely = fn accesses, ways ->
      flow = %{"nodes" => nodes, "edges" => edges.(ways), "regions" => [], "truncated" => false}
      method = Element.new("function", "s", "x.C#m()V", attributes: %{"control_flow" => flow})

      found =
        for {node, events, more} <- accesses,
            do:
              Map.merge(
                %{"nodes" => [node], "lifecycle" => [%{"entity" => "x.E", "events" => events}]},
                more
              )

      joined = Enum.reduce(tl(found), hd(found), &Lifecycle.merge(&2, &1["lifecycle"]))
      %{"lifecycle" => [entry]} = Lifecycle.put_surely(joined, found, method)
      entry["surely"]
    end

    line = [[0, 1], [1, 2], [2, 3], [3, 4]]
    either = [[0, 1], [0, 2], [1, 3], [2, 3], [3, 4]]
    persist = {1, ["persist"], %{}}

    assert surely.([persist, {2, ["update"], %{}}], line) == ["persist", "update"]
    assert surely.([persist, {2, ["update"], %{}}], either) == nil
    # merge(b) may do either, and so may a call that creates or merges.
    assert surely.([persist, {2, ["persist", "update"], %{}}], line) == ["persist"]
    assert surely.([persist, {1, ["persist", "update"], %{}}], line) == nil
    assert surely.([persist, {2, ["update"], %{"runs" => "possible"}}], line) == ["persist"]
  end
end
