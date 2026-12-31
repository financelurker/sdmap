# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapReach.ResultsTest do
  # Not async: it counts function calls.
  use ExUnit.Case, async: false

  alias SdmapReach.CallTargets
  alias SdmapSdk.{Element, Link}

  @hands ["none", "first", "all"]
  @leaves ["none", "none", "none"]

  # A method `name` that makes `calls`, each with how far it fetches the result, and the
  # lambda `used` where only its result being used runs that.
  defp method(name, calls, opts \\ []) do
    used = opts[:used]

    nodes =
      [%{"kind" => "initial"}] ++
        for({to, _how} <- calls, do: %{"kind" => "call", "method" => "o.C##{to}()V"}) ++
        if(used, do: [%{"kind" => "call", "lambda" => true, "method" => lambda(name)}], else: []) ++
        [%{"kind" => "return"}, %{"kind" => "final"}]

    results = %{
      "calls" =>
        for({{_to, how}, i} when how != nil <- Enum.with_index(calls, 1), into: %{}) do
          {Integer.to_string(i), how}
        end,
      "used" => if(used, do: %{Integer.to_string(length(calls) + 1) => used}, else: %{})
    }

    flow = %{"nodes" => nodes, "edges" => [], "truncated" => false, "results" => results}
    entry = if opts[:entry], do: %{"result_used" => true}, else: %{}
    function("o.C##{name}()V", Map.put(entry, "control_flow", flow))
  end

  defp lambda(name), do: "o.C#lambda$#{name}$0()V"
  defp function(key, attributes), do: Element.new("function", "app", key, attributes: attributes)

  # What the links say once settled: by the names of the methods.
  defp settled(methods) do
    lambdas =
      for %{key: "o.C#" <> name, attributes: %{"control_flow" => flow}} <- methods,
          map_size(flow["results"]["used"]) > 0,
          do: function(lambda(hd(String.split(name, "("))), %{})

    table = Element.new("dataset", "app", "sql t")
    elements = methods ++ lambdas ++ [table]
    by_id = Map.new(elements, &{&1.id, &1})
    by_key = Map.new(elements, &{&1.key, &1.id})

    calls =
      for %{attributes: %{"control_flow" => %{"nodes" => nodes}}} = m <- methods,
          %{"kind" => "call", "method" => key} = node <- nodes,
          to = by_key[key],
          to != nil,
          uniq: true do
        Link.new("calls", m.id, to, if(node["lambda"], do: %{"runs" => "possible"}, else: %{}))
      end

    writes = for l <- lambdas, do: Link.new("writes", l.id, table.id, %{})
    {_elements, links, _targets, _index} = CallTargets.settled(elements, calls ++ writes, by_id)

    for %{type: "calls"} = l <- links, into: %{} do
      {{name(by_id[l.from]), name(by_id[l.to])}, Map.take(l.attributes, ["runs", "unused"])}
    end
  end

  defp name(%{key: "o.C#" <> name}), do: name |> String.split("(") |> hd()

  defp store(how \\ "first"), do: method("store", [], used: how)
  @save {"store", "lambda$store$0"}

  test "code in what a method returns surely runs if every caller lets it" do
    assert settled([store(), method("a", [{"store", ["all", "all", "all"]}])])[@save] == %{}

    # Started only, which is enough for the first element but not for all.
    started = method("a", [{"store", ["first", "first", "first"]}])
    assert settled([store("first"), started])[@save] == %{}
    assert settled([store("all"), started])[@save] == %{"runs" => "possible"}
    assert settled([store("unknown"), started])[@save] == %{"runs" => "possible"}

    # Nobody calls it, or one that does not show what it does with it.
    assert settled([store()])[@save] == %{"runs" => "possible"}
    all = method("a", [{"store", ["all", "all", "all"]}])
    unknown = method("b", [{"store", nil}])
    assert settled([store(), all, unknown])[@save] == %{"runs" => "possible"}
  end

  test "a method that hands the result on leaves it to its callers" do
    on = method("on", [{"store", @hands}])
    assert settled([store(), on])[@save] == %{"runs" => "possible"}
    assert settled([store(), on, method("a", [{"on", ["all", "all", "all"]}])])[@save] == %{}
    # A framework uses what this one returns.
    entry = method("on", [{"store", @hands}], entry: true)
    assert settled([store(), entry])[@save] == %{}
    # Methods that only hand it to each other have no caller that uses it.
    links = settled([store(), method("on", [{"store", @hands}, {"on", @hands}])])
    assert links[@save] == %{"runs" => "possible"}
  end

  test "a call that leaves the result alone does nothing" do
    left = method("a", [{"store", @leaves}])
    links = settled([store(), left])
    assert links[{"a", "store"}] == %{"unused" => true}
    # Who leaves it alone says nothing of the others.
    links = settled([store(), left, method("b", [{"store", ["all", "all", "all"]}])])
    assert links[{"a", "store"}] == %{"unused" => true}
    assert links[{"b", "store"}] == %{}
    assert links[@save] == %{}

    # By way of one that hands it on, too.
    on = method("on", [{"store", @hands}])
    links = settled([store(), on, method("a", [{"on", @leaves}])])
    assert links[{"a", "on"}] == %{"unused" => true}
    assert links[{"on", "store"}] == %{}

    # What the method does besides runs in any case.
    busy = method("store", [{"check", nil}], used: "first")
    check = function("o.C#check()V", %{})
    links = settled([busy, check, left])
    assert links[{"a", "store"}] == %{}
  end

  test "the work grows with the number of methods that hand a result on" do
    count = fn n ->
      chain =
        for i <- 1..n do
          method("on#{i}", [{if(i == 1, do: "store", else: "on#{i - 1}"), @hands}])
        end

      methods = [store(), method("a", [{"on#{n}", ["all", "all", "all"]}]) | chain]
      SdmapTest.CallCount.total([SdmapReach.Results], fn -> settled(methods) end)
    end

    assert count.(400) / count.(200) < 2.2
  end
end
