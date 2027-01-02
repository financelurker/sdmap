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
    assert %{"ChangeService#setter" => {"orders", ["update"], nil, _}} = deferred()

    assert %{"ChangeService#setter" => {"orders", ["update"], "possible", _}} =
             deferred(rolled_back(["setter"]))
  end

  test "what the code may roll back is a change only in a transaction that writes" do
    writes = %{}
    reads = %{"readOnly" => true}

    # `sometimes` changes an order, the two others call it: it may roll back itself, or they.
    for marking <- [["sometimes"], ["callsSometimes", "alsoCallsSometimes"]] do
      runs = fn one, other ->
        settings = %{"callsSometimes" => one, "alsoCallsSometimes" => other}

        for marked <- [[], marking],
            do:
              marked |> rolled_back(settings) |> deferred() |> Map.get("ChangeService#sometimes")
      end

      assert runs.(reads, reads) == [nil, nil]
      assert [{_, _, nil, _}, {_, _, "possible", _}] = runs.(writes, writes)
      assert [{_, _, "possible", _}, {_, _, "possible", _}] = runs.(reads, writes)
      # Without a known transaction, there is none to roll back.
      assert runs.(nil, nil) == [nil, nil]
    end
  end

  # The application where these methods of its `ChangeService` may roll back the transaction
  # round them between their start and the first step, and with these settings of `@Transactional`.
  defp rolled_back(methods, settings \\ %{}) do
    input = callbacks_app()
    undo = "org.springframework.transaction.TransactionStatus#setRollbackOnly()V"

    mark = fn %{"nodes" => nodes, "edges" => edges} = flow ->
      at = length(nodes)
      steps = [%{"from" => 0, "to" => at}, %{"from" => at, "to" => 1}]
      nodes = nodes ++ [%{"kind" => "call", "method" => undo}]
      %{flow | "nodes" => nodes, "edges" => edges ++ steps}
    end

    set = fn values ->
      type = "org.springframework.transaction.annotation.Transactional"
      if values, do: [%{"type" => type, "values" => values}], else: []
    end

    elements =
      for e <- input.elements do
        name = e.key && e.key |> name() |> String.replace_prefix("io.sdmap.cb.ChangeService#", "")
        e = if name in methods, do: update_in(e.attributes["control_flow"], mark), else: e

        if is_map_key(settings, name),
          do: put_in(e.attributes["annotations"], set.(settings[name])),
          else: e
      end

    %{input | elements: elements}
  end

  test "a change is none where the code rolls the transaction back on every way" do
    input = callbacks_app()
    undo = "org.springframework.transaction.TransactionStatus#setRollbackOnly()V"

    # Before each `return`.
    rolled_back = fn %{"nodes" => nodes} = flow ->
      at = length(nodes)
      returns = for {%{"kind" => "return"}, i} <- Enum.with_index(nodes), do: i

      edges =
        for e <- flow["edges"], do: if(e["to"] in returns, do: %{e | "to" => at}, else: e)

      nodes = nodes ++ [%{"kind" => "call", "method" => undo}]

      %{
        flow
        | "nodes" => nodes,
          "edges" => edges ++ for(i <- returns, do: %{"from" => at, "to" => i})
      }
    end

    for name <- ["ChangeService#setter", "ChangeService#lambda$inTemplate$1"] do
      elements =
        for e <- input.elements do
          if e.type == "function" and String.contains?(e.key, name <> "("),
            do: update_in(e.attributes["control_flow"], rolled_back),
            else: e
        end

      assert is_map_key(deferred(input), name)
      refute is_map_key(deferred(%{input | elements: elements}), name)
    end
  end

  @added "#_persistence_get_status("

  test "what the provider of JPA adds to a class to load a field changes nothing" do
    change = fn interface, line? ->
      input = callbacks_app()

      elements =
        for e <- renamed(input.elements) do
          case e do
            %{type: "unit"} ->
              put_in(e.attributes["interfaces"], [interface])

            %{attributes: %{"control_flow" => %{"nodes" => _}}} ->
              if line? or not String.contains?(e.key, @added),
                do: e,
                else: update_in(e.attributes["control_flow"]["nodes"], &without_lines/1)

            _ ->
              e
          end
        end

      deferred(%{input | elements: elements})["ChangeService#setter"]
    end

    woven = "org.eclipse.persistence.internal.weaving.PersistenceWeaved"
    assert change.(woven, false) == nil
    # Code of the application with such a name, or a class that no provider changed.
    assert {"orders", ["update"], nil, _} = change.(woven, true)
    assert {"orders", ["update"], nil, _} = change.("x.Other", false)
  end

  test "a field of an embedded object that is not stored changes nothing" do
    change = fn field, more ->
      input = callbacks_app()
      order = Enum.find(input.elements, &(&1.type == "unit" and &1.name == "Order"))
      part = "x.Part"
      fields = [Map.merge(%{"name" => "cached", "type" => "int"}, field)]
      attributes = Map.merge(order.attributes, %{"super" => nil, "fields" => fields})
      unit = %{order | id: "part", key: part, name: "Part", attributes: attributes}

      # `status.cached = …` in the setter.
      of = %{"field" => "status", "in" => order.key, "of" => %{"this" => true}}
      cached = %{"class" => part, "field" => "cached", "of" => of}
      status = Map.merge(of, %{"kind" => "write", "class" => order.key})

      writes = fn
        %{"kind" => "write"} = node -> Map.merge(node, cached)
        %{"kind" => "return"} when more == :other -> status
        node -> node
      end

      held = &if(&1["name"] == "status", do: %{&1 | "type" => part}, else: &1)

      elements =
        for e <- input.elements do
          cond do
            e.id == order.id ->
              update_in(e.attributes["fields"], &Enum.map(&1, held))

            String.contains?(e.key || "", "Order#setStatus(") ->
              update_in(e.attributes["control_flow"]["nodes"], &Enum.map(&1, writes))

            true ->
              e
          end
        end

      # JPA reads the getter of `cached`.
      links =
        for l <- input.links do
          if more == :mapped and l.type == "maps" and l.from == order.id,
            do: update_in(l.attributes["fields"], &[%{"field" => "status.cached"} | &1]),
            else: l
        end

      deferred(%{input | elements: [unit | elements], links: links})["ChangeService#setter"]
    end

    transient = %{"access" => ["private", "transient"]}
    assert {"orders", ["update"], nil, _} = change.(%{"access" => ["private"]}, nil)
    assert change.(transient, nil) == nil
    assert change.(%{"annotations" => [%{"type" => "jakarta.persistence.Transient"}]}, nil) == nil
    assert {"orders", ["update"], nil, _} = change.(transient, :mapped)
    assert {"orders", ["update"], nil, _} = change.(transient, :other)
  end

  defp without_lines(nodes), do: Enum.map(nodes, &Map.delete(&1, "line"))

  # The elements with the setter of the status under the name of a method that a provider adds.
  defp renamed(%Element{} = e),
    do: %{e | key: renamed(e.key), name: renamed(e.name), attributes: renamed(e.attributes)}

  defp renamed(%{} = map), do: Map.new(map, fn {k, v} -> {k, renamed(v)} end)
  defp renamed(list) when is_list(list), do: Enum.map(list, &renamed/1)
  defp renamed(text) when is_binary(text), do: String.replace(text, "#setStatus(", @added)
  defp renamed(other), do: other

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
