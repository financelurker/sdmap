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
        [get, one, two] = for m <- ~w(get one two), do: method(web, m)
        {handler, new} = {method(handlers, "handle"), constructor(error)}

        {[web, handlers, error, get, one, two, handler, new | elements],
         [
           handles(handler, web, [error.key]),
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

      SdmapTest.CallCount.total([Errors, SdmapReach.Effects, Index], fn ->
        Errors.settle(elements, links, targets, by_id)
      end)
    end

    assert count.(200) < 2.2 * count.(100)
  end
end
