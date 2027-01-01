# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.ErrorsTest do
  # Counts function calls.
  use ExUnit.Case, async: false

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  alias SdmapReach.{CallTargets, Errors}
  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSdk.Aspect.Index

  ## Handlers.missing handles o.Missing, Handlers.other an exception of a
  ## library, for the methods of Web. o.Gone extends o.Missing.

  defp class(name, attributes \\ %{}),
    do: Element.new("unit", "app", "o." <> name, attributes: attributes)

  defp method(class, name, attributes \\ %{}) do
    Element.new("function", "app", "#{class.key}##{name}()V",
      parent: class.id,
      attributes: Map.put_new(attributes, "kind", "method")
    )
  end

  defp constructor(class), do: method(class, "<init>", %{"kind" => "constructor"})
  defp calls(from, to, attributes \\ %{}), do: Link.new("calls", from.id, to.id, attributes)

  defp handles(from, class, errors) do
    Aspect.intercepts(from.id, class.id,
      phase: "after_throwing",
      mechanism: "pipeline",
      stage: "handling",
      settings: %{"error_handling" => %{"exceptions" => errors}}
    )
  end

  defp app do
    web = class("Web")
    handlers = class("Handlers")
    missing = class("Missing", %{"super" => "java.lang.RuntimeException"})
    gone = class("Gone", %{"super" => "o.Missing"})

    %{
      web: web,
      get: method(web, "get"),
      all: method(web, "all"),
      handlers: handlers,
      on_missing: method(handlers, "missing"),
      on_other: method(handlers, "other"),
      missing: missing,
      missing_new: constructor(missing),
      gone: gone,
      gone_new: constructor(gone)
    }
  end

  defp links(app) do
    [
      handles(app.on_missing, app.web, ["o.Missing"]),
      handles(app.on_other, app.web, ["lib.Other"]),
      calls(app.gone_new, app.missing_new)
    ]
  end

  defp settle(elements, links),
    do: Errors.settle(elements, links, CallTargets.find(elements, links), by_id(elements))

  defp by_id(elements), do: Map.new(elements, &{&1.id, &1})

  # The handlers of each method of Web, as readers find them, the same forward and backward.
  defp handlers(app, more \\ [], links) do
    elements = settle(Map.values(app) ++ more, links(app) ++ links)
    index = Index.new(by_id(elements), links(app) ++ links)
    of = &for(l <- Index.interceptors(index, &1.id), do: index.by_id[l.from].name)

    for m <- [app.get, app.all], into: %{} do
      for l <- links(app), l.type == "intercepts" do
        assert m.id in Index.places(index, l) == index.by_id[l.from].name in of.(m)
      end

      {m.name |> String.split("#") |> List.last(), of.(m) |> Enum.sort() |> Enum.map(&short/1)}
    end
    |> Map.new(fn {name, of} -> {short(name), of} end)
  end

  defp short(name), do: name |> String.split("#") |> List.last() |> String.replace("()V", "")

  test "an error of the map occurs only where the code creates one, any other everywhere" do
    app = app()
    assert handlers(app, []) == %{"get" => ["other"], "all" => ["other"]}

    assert handlers(app, [calls(app.get, app.missing_new)]) ==
             %{"get" => ["missing", "other"], "all" => ["other"]}
  end

  test "code that runs for any error is sure where the method always fails" do
    app = app()

    flow = fn last ->
      %{
        "nodes" => for(kind <- ["initial", last, "final"], do: %{"kind" => kind}),
        "edges" => [%{"from" => 0, "to" => 1}],
        "truncated" => false
      }
    end

    runs = fn last, attributes ->
      %{get: get} = put_in(app.get.attributes["control_flow"], flow.(last))

      after_error =
        Link.new(
          "intercepts",
          app.on_other.id,
          get.id,
          Map.put(attributes, "phase", "after_throwing")
        )

      elements = settle([app.web, get, app.handlers, app.on_other], [after_error])
      [l] = Index.interceptors(Index.new(by_id(elements), [after_error]), get.id)
      {hd(for e <- elements, e.id == get.id, do: e.attributes["errors"]), l.attributes["runs"]}
    end

    assert runs.("throw", %{}) == {%{"always" => true}, "always"}
    assert runs.("return", %{}) == {nil, nil}
    # Whether this code is there is not known.
    assert runs.("throw", %{"heuristic" => true}) == {%{"always" => true}, nil}
  end

  test "one of a class below counts, also behind calls to an interface" do
    app = app()
    service = class("Service", %{"kind" => "interface"})
    declared = method(service, "find", %{"access" => ["abstract"]})
    impl = class("ServiceImpl", %{"interfaces" => ["o.Service"]})
    find = method(impl, "find", %{"control_flow" => %{"nodes" => [], "edges" => []}})

    links = [
      calls(app.get, declared, %{"dispatch" => true}),
      Link.new("implements", impl.id, service.id),
      Link.new("implements", find.id, declared.id),
      calls(find, app.gone_new)
    ]

    assert handlers(app, [service, declared, impl, find], links) ==
             %{"get" => ["missing", "other"], "all" => ["other"]}
  end

  test "an error from code that intercepts the method counts, one of the handler itself does not" do
    app = app()
    check = method(app.handlers, "check")
    before = Aspect.intercepts(check.id, app.get.id, phase: "before", mechanism: "proxy")
    created = [calls(check, app.missing_new), calls(app.on_other, app.missing_new)]

    assert %{"get" => ["check", "missing", "other"], "all" => ["other"]} =
             handlers(app, [check], [before | created])

    assert handlers(app, tl(created)) == %{"get" => ["other"], "all" => ["other"]}
  end

  test "an error that a static initializer creates may occur anywhere" do
    app = app()
    errors = class("Known")
    init = method(errors, "<clinit>", %{"kind" => "static_initializer"})

    assert handlers(app, [errors, init], [calls(init, app.missing_new)]) ==
             %{"get" => ["missing", "other"], "all" => ["missing", "other"]}
  end

  test "a method that hands on the class of an error counts as one that creates it" do
    app = app()

    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "call", "method" => "lib.X#orThrow()V", "arguments" => [nil, "Gone.class"]}
      ],
      "edges" => [%{"from" => 0, "to" => 1}]
    }

    app = put_in(app.get.attributes["control_flow"], flow)
    assert handlers(app, []) == %{"get" => ["missing", "other"], "all" => ["other"]}
  end

  ## Code with throws and handlers

  # A flow of `nodes` in a row, from 1 on, between start and end.
  defp flow(nodes, regions \\ [], more \\ %{}) do
    nodes = [%{"kind" => "initial"} | nodes] ++ [%{"kind" => "final"}]

    edges =
      for {%{"kind" => kind}, i} <- Enum.with_index(Enum.drop(nodes, -1)), kind != "throw" do
        %{"from" => i, "to" => i + 1}
      end

    regions =
      for {exception, nodes, handler} <- regions,
          do: %{"exception" => exception, "nodes" => nodes, "handler" => handler}

    Map.merge(
      %{"nodes" => nodes, "edges" => edges, "regions" => regions, "truncated" => false},
      more
    )
  end

  defp call(to), do: %{"kind" => "call", "method" => to.key}
  defp create(new), do: %{"kind" => "create", "class" => "o.X", "method" => new.key}
  defp throws(values), do: for({i, value} <- values, do: %{"node" => i, "value" => value})
  @throw %{"kind" => "throw"}
  @return %{"kind" => "return"}

  # Whether o.Gone, which `down` creates with this flow, may come out of `get`
  # with that one.
  defp comes_out?(get, down) do
    app = app()
    deep = method(app.web, "deep")
    app = put_in(app.get.attributes["control_flow"], get.(deep))
    deep = put_in(deep.attributes["control_flow"], down.(app.gone_new))
    handlers = handlers(app, [deep], [calls(app.get, deep), calls(deep, app.gone_new)])
    "missing" in handlers["get"]
  end

  defp thrown(new),
    do: flow([create(new), @throw], [], %{"thrown" => throws([{2, %{"node" => 1}}])})

  defp returned(new), do: flow([create(new), @return])

  test "a catch stops the errors of its class and those below" do
    catching = fn exception -> &flow([call(&1), @return, @return], [{exception, [1], 3}]) end

    assert comes_out?(&flow([call(&1), @return]), &thrown/1)
    refute comes_out?(catching.("o.Gone"), &thrown/1)
    refute comes_out?(catching.("o.Missing"), &thrown/1)
    refute comes_out?(catching.("java.lang.RuntimeException"), &thrown/1)
    assert comes_out?(catching.("o.Other"), &thrown/1)
    # It names the class of a library that no class here is known to extend.
    assert comes_out?(catching.("lib.Other"), &thrown/1)
    # The call is not in the `try`.
    assert comes_out?(&flow([call(&1), @return, @return], [{"any", [2], 3}]), &thrown/1)
  end

  # Whether o.Gone, which a listener throws, may come out of `get`, which sends the event with
  # this flow, by the attributes of the link of the listener.
  defp heard?(flow, attributes) do
    app = app()
    listener = method(app.handlers, "on", %{"control_flow" => thrown(app.gone_new)})
    event = Element.new("message", "app", "event")
    app = put_in(app.get.attributes["control_flow"], flow)

    links = [
      Link.new("publishes", app.get.id, event.id, %{"nodes" => [1]}),
      Link.new("listens", listener.id, event.id, attributes),
      calls(listener, app.gone_new)
    ]

    "missing" in handlers(app, [listener, event], links)["get"]
  end

  test "an error of a listener comes to who sends the event, if that waits for it" do
    send = %{"kind" => "call", "method" => "lib.Events#publish()V"}
    sends = flow([send, @return])
    catches = flow([send, @return, @return], [{"o.Gone", [1], 3}])

    assert heard?(sends, %{"synchronous" => true})
    refute heard?(catches, %{"synchronous" => true})
    refute heard?(sends, %{"synchronous" => true, "errors" => "contained"})
    refute heard?(sends, %{})
    refute heard?(sends, %{"synchronous" => false})
    refute heard?(sends, %{"synchronous" => true, "phase" => "after_commit"})

    # Where the transaction ends, the handler round the event is left.
    assert heard?(catches, %{"phase" => "before_commit"})
    refute heard?(catches, %{"synchronous" => false, "phase" => "before_commit"})
  end

  test "a handler that throws the error again leaves it to the next one" do
    again = fn regions -> &flow([call(&1), @return, @throw, @return], regions) end

    assert comes_out?(again.([{"any", [1], 3}]), &thrown/1)
    refute comes_out?(again.([{"any", [1], 3}, {"o.Gone", [1, 2, 3], 4}]), &thrown/1)
  end

  test "an error that the code creates leaves where the code throws it" do
    own = fn regions, thrown ->
      app = app()
      code = flow([create(app.gone_new), @throw, @return], regions, %{"thrown" => throws(thrown)})
      app = put_in(app.get.attributes["control_flow"], code)
      "missing" in handlers(app, [calls(app.get, app.gone_new)])["get"]
    end

    assert own.([], [{2, %{"node" => 1}}])
    refute own.([{"o.Gone", [2], 3}], [{2, %{"node" => 1}}])
    # Only the creation is in the `try`.
    assert own.([{"o.Gone", [1], 3}], [{2, %{"node" => 1}}])
  end

  test "in doubt an error comes out: returned, kept or thrown by who gets it" do
    assert comes_out?(&flow([call(&1), @return]), &returned/1)

    # try { throw deep(); } catch (Gone e) { … } catches it, but the call could also throw one.
    throwing =
      &flow([call(&1), @throw, @return], [{"o.Gone", [1], 3}], %{
        "thrown" => throws([{2, %{"node" => 1}}])
      })

    assert comes_out?(throwing, &returned/1)

    # It keeps one in a field, and the caller throws what the field holds.
    app = app()
    keep = method(app.web, "keep", %{"control_flow" => returned(app.gone_new)})

    field =
      flow([call(keep), @return, @throw], [{"any", [1], 2}], %{
        "thrown" => throws([{3, %{"static" => "o.Web#last"}}])
      })

    app = put_in(app.all.attributes["control_flow"], field)

    assert %{"all" => ["missing", "other"]} =
             handlers(app, [keep], [calls(app.all, keep), calls(keep, app.gone_new)])
  end

  test "a lambda throws where the code uses it" do
    used = fn regions ->
      &flow(
        [
          &1 |> call() |> Map.put("lambda", true),
          %{"kind" => "call", "method" => "lib.X#run()V", "from" => [%{"node" => 1}]},
          @return,
          @return
        ],
        regions
      )
    end

    refute comes_out?(used.([{"o.Gone", [1, 2], 4}]), &thrown/1)
    assert comes_out?(used.([{"o.Gone", [1], 4}]), &thrown/1)
  end

  ## What code outside the map may cause

  test "an error that only some code causes counts where the method leads to such code" do
    from = %{
      "library" => ["lib.Other"],
      "calls" => ["std.Error"],
      "created" => ["lib.Own"]
    }

    # What the methods that `get` leads to call, and the errors that count for it.
    counted = fn nodes, platform ->
      app = app()
      deep = method(app.handlers, "deep", %{"control_flow" => flow(nodes, [], platform)})
      code = %{"control_flow" => flow([call(deep), @return]), "errors_from" => from}
      get = %{app.get | attributes: Map.merge(app.get.attributes, code)}
      app = put_in(app.all.attributes["errors_from"], from)
      app = %{app | get: get}
      links = [handles(app.on_other, app.web, ["std.Error", "lib.Own", "lib.Any"])]
      elements = settle([deep | Map.values(app)], links(app) ++ [calls(app.get, deep) | links])

      refute Enum.any?(elements, &is_map_key(&1.attributes, "errors_from"))
      refute Enum.any?(elements, &(&1.attributes["control_flow"]["platform"] != nil))
      settled = by_id(elements)
      # No code of it is known, so it may do anything but create one.
      assert settled[app.all.id].attributes["errors"]["possible"] ==
               ["lib.Any", "lib.Other", "std.Error"]

      settled[app.get.id].attributes["errors"]["possible"]
    end

    call = &%{"kind" => "call", "method" => &1}
    new = &%{"kind" => "create", "class" => &1, "method" => &1 <> "#<init>()V"}

    assert counted.([@return], %{}) == ["lib.Any"]
    standard = Map.put(call.("std.X#x()V"), "standard_library", true)
    assert counted.([standard], %{}) == ["lib.Any", "std.Error"]
    assert counted.([call.("lib.X#x()V")], %{}) == ["lib.Any", "lib.Other", "std.Error"]

    assert counted.([new.("lib.Own")], %{}) ==
             ["lib.Any", "lib.Other", "lib.Own", "std.Error"]

    # Objects of the standard library, one of an error: that causes only itself.
    assert counted.([new.("std.List")], %{"platform" => %{"std.List" => []}}) ==
             ["lib.Any", "std.Error"]

    sub = %{"platform" => %{"std.Sub" => ["std.Error"]}}
    assert counted.([new.("std.Sub")], sub) == ["lib.Any", "std.Error"]

    assert counted.([new.("std.Else")], %{"platform" => %{"std.Else" => ["std.Top"]}}) == [
             "lib.Any"
           ]
  end

  test "constructors and lambdas get no handler" do
    app = app()
    lambda = method(app.web, "lambda$get$0", %{"access" => ["synthetic"]})
    new = constructor(app.web)
    settled = by_id(settle([lambda, new | Map.values(app)], links(app)))
    assert settled[new.id].attributes["errors"] == %{"possible" => []}
    assert settled[lambda.id].attributes["errors"] == %{"possible" => []}
  end

  test "a handler does not handle the errors of another one" do
    app = app()
    own = method(app.web, "own")
    links = links(app) ++ [handles(own, app.web, ["lib.Third"])]
    elements = settle([own | Map.values(app)], links)

    assert Enum.find(elements, &(&1.id == own.id)).attributes["errors"] == %{"possible" => []}
    index = Index.new(by_id(elements), links)
    assert Index.interceptors(index, own.id) == []
    assert length(Index.interceptors(index, app.get.id)) == 2
  end

  test "the one handler of a method that always throws stays only if nothing may catch the error" do
    app = app()
    errors = %{"handled_by" => app.on_other.key}
    app = put_in(app.get.attributes["errors"], errors)
    around = class("Around")

    code = fn regions ->
      flow = %{
        "nodes" => [
          %{"kind" => "initial"},
          %{"kind" => "call"},
          %{"kind" => "return"},
          %{"kind" => "return"},
          %{"kind" => "final"}
        ],
        "edges" => for({f, t} <- [{0, 1}, {1, 2}, {2, 4}, {3, 4}], do: %{"from" => f, "to" => t}),
        "regions" => regions,
        "truncated" => false
      }

      steps = [%{"layer" => "java", "kind" => "proceed", "nodes" => [1]}]
      method(around, "round", %{"control_flow" => flow, "steps" => steps})
    end

    settled = fn code ->
      round = Aspect.intercepts(code.id, app.get.id, phase: "around", mechanism: "proxy")
      elements = settle([around, code | Map.values(app)], [round | links(app)])
      links = [round | links(app)]
      index = Index.new(by_id(elements), links)

      {runs, _place} = index |> Index.interceptors(app.get.id) |> Index.runs()
      for {l, runs} <- runs, do: {short(index.by_id[l.from].name), runs}
    end

    assert settled.(code.([])) == [{"round", :always}, {"other", :always}]
    caught = [%{"nodes" => [1], "handler" => 3, "exception" => "any"}]
    assert settled.(code.(caught)) == [{"round", :always}, {"other", :possible}]
  end

  test "without handlers, nothing changes" do
    app = app()
    elements = Map.values(app)
    assert settle(elements, [calls(app.get, app.missing_new)]) == elements
  end

  # N controllers, each with a chain of calls down to an exception of its own.
  defp wide(n) do
    for i <- 1..n, reduce: {[], []} do
      {elements, links} ->
        [web, handlers, error] = for c <- ~w(Web Handlers Error), do: class("#{c}#{i}")
        {handler, new} = {method(handlers, "handle"), constructor(error)}
        two = method(web, "two", %{"control_flow" => thrown(new)})
        caught = &flow([call(&1), @return, @return], [{"lib.Other", [1], 3}])
        one = method(web, "one", %{"control_flow" => caught.(two)})
        from = %{"library" => ["lib.Other"]}
        get = method(web, "get", %{"control_flow" => caught.(one), "errors_from" => from})

        {[web, handlers, error, get, one, two, handler, new | elements],
         [
           handles(handler, web, [error.key, "lib.Other"]),
           calls(get, one),
           calls(one, two),
           calls(two, new) | links
         ]}
    end
  end

  test "the work grows with the calls" do
    count = fn n ->
      {elements, links} = wide(n)
      targets = CallTargets.find(elements, links)
      by_id = by_id(elements)

      SdmapTest.CallCount.total([Errors, SdmapReach.Escapes, SdmapReach.Effects, Index], fn ->
        Errors.settle(elements, links, targets, by_id)
      end)
    end

    assert count.(200) < 2.2 * count.(100)
  end

  test "the work grows with the senders and listeners of an event, not with their pairs" do
    count = fn n ->
      app = app()
      event = Element.new("message", "app", "event")
      senders = for i <- 1..n, do: method(app.web, "send#{i}")
      listeners = for i <- 1..n, do: method(app.handlers, "on#{i}")

      links =
        links(app) ++
          for(s <- senders, do: Link.new("publishes", s.id, event.id, %{"nodes" => [1]})) ++
          for(
            l <- listeners,
            link <- [
              Link.new("listens", l.id, event.id, %{"synchronous" => true}),
              calls(l, app.gone_new)
            ],
            do: link
          )

      elements = [event | Map.values(app) ++ senders ++ listeners]
      targets = CallTargets.find(elements, links)

      SdmapTest.CallCount.total([Errors, SdmapReach.Escapes, SdmapReach.Effects, Index], fn ->
        Errors.settle(elements, links, targets, by_id(elements))
      end)
    end

    assert count.(200) < 2.2 * count.(100)
  end
end
