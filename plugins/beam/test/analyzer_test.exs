# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.AnalyzerTest do
  use ExUnit.Case, async: true

  import SdmapBeamAnalyzer.TestHelper

  doctest SdmapBeamAnalyzer.Otp
  doctest SdmapBeamAnalyzer.Resources
  doctest SdmapBeamAnalyzer.Sources

  alias SdmapBeamAnalyzer.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  @golden Path.expand("golden/sample-release.jsonl", __DIR__)
  @versions Path.expand("../../../libs/beam/test/fixtures/versions", __DIR__)

  defp canonical(contribution) do
    elements = contribution.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = contribution.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- Enum.sort_by(contribution.diagnostics, &{&1.location, &1.code}) do
        %{
          "severity" => Atom.to_string(d.severity),
          "code" => Atom.to_string(d.code),
          "message" => d.message,
          "location" => d.location
        }
      end

    Enum.map_join(elements ++ links ++ diagnostics, &(CanonicalJson.encode!(&1) <> "\n"))
  end

  defp by_key(contribution, type, key),
    do: Enum.find(contribution.elements, &(&1.type == type and &1.key == key))

  test "matches the golden file for the sample release" do
    {:ok, contribution} = Analyzer.analyze(input(files(release()), code()))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "reads the release, its applications and their dependencies" do
    {:ok, c} = Analyzer.analyze(input())

    artifact = by_key(c, "artifact", "artifact")
    assert artifact.name == "sample 0.1.0"
    assert artifact.layers == ["elixir", "erlang"]

    assert artifact.attributes == %{
             "layout" => "otp-release",
             "release" => "sample",
             "version" => "0.1.0",
             "erts_version" => "17.1.3"
           }

    greeter = by_key(c, "library", "path:lib/greeter-0.1.0")
    assert greeter.parent == artifact.id
    assert greeter.attributes["applications"] == ["counter", "elixir", "kernel", "stdlib"]
    assert by_key(c, "library", "path:lib/kernel-11.0.5").attributes["otp"] == true

    depends =
      for l <- c.links,
          l.from == greeter.id,
          do: Enum.find(c.elements, &(&1.id == l.to)).attributes["application"]

    assert Enum.sort(depends) == ["counter", "elixir", "kernel", "stdlib"]
  end

  test "provides every type of element and link it contributes" do
    {:ok, c} = Analyzer.analyze(input())
    types = MapSet.new(c.elements ++ c.links, & &1.type)
    provided = MapSet.new(Analyzer.provides(), &(&1 |> String.split(":") |> hd()))
    assert MapSet.subset?(types, provided)
  end

  test "the public API is the exported functions and macros and the callbacks" do
    {:ok, c} = Analyzer.analyze(input())
    by_id = Map.new(c.elements, &{&1.id, &1})

    api =
      for l <- c.links,
          l.type == "exposes",
          op = by_id[l.to],
          do: {by_id[l.from].key, op.key, op.name, op.attributes["beam"]}

    keys = for {from, _, _, _} <- api, do: from

    # Not the functions that the compiler generates, nor private ones.
    refute "Greeter.Failure#__struct__/0" in keys
    refute "Greeter.Size#__protocol__/1" in keys
    refute Enum.any?(keys, &String.contains?(&1, "-fun-"))
    refute "counter_server#bump/1" in keys

    assert {"counter_server#start_link/0", "beam counter counter_server#start_link/0",
            "counter_server:start_link/0",
            %{"module" => "counter_server", "function" => "start_link", "arity" => 0}} in api

    assert {"Greeter#greet/1", "beam greeter Greeter#greet/1", "Greeter.greet/1",
            %{"module" => "Greeter", "function" => "greet", "arity" => 1, "callback" => true}} in api

    assert {"Greeter.Hello#shout/1", "beam greeter Greeter.Hello#shout/1",
            "Greeter.Hello.shout/1",
            %{"module" => "Greeter.Hello", "function" => "shout", "arity" => 1, "macro" => true}} in api

    # Each function exposes the contract of its own address, in its
    # application's namespace.
    assert Enum.all?(api, fn {from, key, _, _} -> String.ends_with?(key, " " <> from) end)
  end

  test "a struct has its fields, and a unit references the units its module names" do
    {:ok, c} = Analyzer.analyze(input())

    assert by_key(c, "unit", "Greeter.Point").attributes["fields"] == [
             %{"name" => "x", "access" => ["public"]},
             %{"name" => "y", "access" => ["public"]}
           ]

    # Not the field that marks an exception.
    assert by_key(c, "unit", "Greeter.Failure").attributes["fields"] == [
             %{"name" => "message", "access" => ["public"]}
           ]

    refute Map.has_key?(by_key(c, "unit", "Greeter.Hello").attributes, "fields")

    keys = Map.new(c.elements, &{&1.id, &1.key})

    # A call of another module and the implementation that a consolidated
    # protocol names.
    assert Enum.sort(for l <- c.links, l.type == "references", do: {keys[l.from], keys[l.to]}) ==
             [
               {"Greeter.Hello", "counter_server"},
               {"Greeter.Size", "Greeter.Size.List"},
               {"Greeter.Size.List", "Greeter.Size"}
             ]
  end

  test "links the calls between functions of the map and to anonymous functions" do
    {:ok, c} = Analyzer.analyze(input())
    keys = Map.new(c.elements, &{&1.id, &1.key})

    calls =
      for l <- c.links,
          l.type == "calls",
          do: {keys[l.from], keys[l.to], l.attributes["order"]}

    # Also the calls in code that Elixir writes for structs, exceptions and
    # protocols.
    assert Enum.sort(calls) == [
             {"Greeter#greet_with/2", "Greeter#greet/1", 0},
             {"Greeter.Failure#__struct__/1", "Greeter.Failure#-__struct__/1-fun-0-/2", 0},
             {"Greeter.Failure#exception/1", "Greeter.Failure#exception/1", 0},
             {"Greeter.Hello#-greet_all/1-fun-0-/1", "Greeter.Hello#greet/1", 0},
             {"Greeter.Hello#greet_all/1", "Greeter.Hello#-greet_all/1-fun-0-/1", 0},
             {"Greeter.Hello#start_counter/0", "counter_server#start_link/0", 0},
             {"Greeter.Hello#uses_secret/0", "Greeter.Hello#secret/0", 0},
             {"Greeter.Point#__struct__/1", "Greeter.Point#-__struct__/1-fun-0-/2", 0},
             {"Greeter.Size#impl_for!/1", "Greeter.Size#impl_for/1", 0},
             {"Greeter.Size#size/1", "Greeter.Size#impl_for!/1", 0},
             # The protocol calls `size/1` of the implementation.
             {"Greeter.Size#size/1", "Greeter.Size#size/1", 1},
             {"Greeter.Store#load_configured/0", "Greeter.Store#load/1", 0},
             {"Greeter.Store#load_default/0", "Greeter.Store#load/1", 0},
             {"counter_server#handle_cast/2", "counter_server#bump/1", 0},
             {"counter_server#save/1", "counter_server#data_dir/0", 0}
           ]
  end

  # Behaviours with callbacks of the same name, and modules that call
  # them on a module in a variable.
  @dynamic [
    ~c"-module(dyn_one). -callback only(term()) -> ok. -callback kind() -> atom().",
    ~c"-module(dyn_two). -export([run/1]). -callback kind() -> atom(). run(M) -> M:kind().",
    ~c"-module(dyn_user). -export([go/1]). go(M) -> M:only(1), M:kind()."
  ]

  test "links a call on a module known only at run time to the callback it reaches" do
    files =
      for source <- @dynamic, into: files(release()) do
        {:ok, tokens, _} = :erl_scan.string(source)

        forms =
          for form <- Enum.chunk_while(tokens, [], &chunk_form/2, &{:cont, &1}) do
            {:ok, f} = :erl_parse.parse_form(form)
            f
          end

        {:ok, module, binary} = :compile.forms(forms, [:binary])
        {"lib/counter-0.2.0/ebin/#{module}.beam", binary}
      end

    {:ok, c} = Analyzer.analyze(input(files))
    keys = Map.new(c.elements, &{&1.id, &1.key})

    calls =
      for l <- c.links,
          l.type == "calls",
          keys[l.from] =~ ~r/^(dyn_|Greeter#)/,
          do: {keys[l.from], keys[l.to], l.attributes}

    # The only callback of the name, or the one of the calling behaviour;
    # `dyn_user` calls `kind/0` of either.
    heuristic = %{"order" => 0, "dispatch" => true, "heuristic" => true}

    assert Enum.sort(calls) == [
             {"Greeter#greet_with/2", "Greeter#greet/1", heuristic},
             {"dyn_two#run/1", "dyn_two#kind/0", heuristic},
             {"dyn_user#go/1", "dyn_one#only/1", heuristic}
           ]

    flow = by_key(c, "function", "dyn_user#go/1").attributes["control_flow"]

    assert [
             %{"method" => "dyn_one#only/1", "dispatch" => true, "heuristic" => true},
             %{"dynamic" => "kind/0"} = unresolved
           ] = for(%{"kind" => "call"} = n <- flow["nodes"], do: n)

    assert %{"dynamic" => "only/1"} = hd(for %{"kind" => "call"} = n <- flow["nodes"], do: n)
    assert Map.keys(unresolved) == ["dynamic", "kind", "line", "on"]
    assert unresolved["on"] == %{"parameter" => 0}
  end

  # The BEAM files that `source` gives, compiled as the file `path`, in the
  # application greeter.
  defp compiled(source, path) do
    for {module, binary} <- Code.compile_string(source, path), into: %{} do
      :code.purge(module)
      :code.delete(module)
      {"lib/greeter-0.1.0/ebin/#{module}.beam", binary}
    end
  end

  test "hands on an anonymous function, and calls one it runs" do
    {:ok, c} = Analyzer.analyze(input())
    keys = Map.new(c.elements, &{&1.id, &1.key})

    handed = for l <- c.links, l.attributes["handed"], do: {keys[l.from], keys[l.to]}

    assert {"Greeter.Hello#greet_all/1", "Greeter.Hello#-greet_all/1-fun-0-/1"} in handed

    assert Enum.all?(handed, fn {_, to} ->
             by_key(c, "function", to).attributes["kind"] == "anonymous"
           end)
  end

  test "knows anonymous functions by every name the compiler gives them" do
    source =
      ~c"-module(loops). -export([run/1]). run(X) -> fun Loop(0) -> X; Loop(N) -> Loop(N - X) end."

    {:ok, tokens, _} = :erl_scan.string(source)

    forms =
      for form <- Enum.chunk_while(tokens, [], &chunk_form/2, &{:cont, &1}),
          do: form |> :erl_parse.parse_form() |> elem(1)

    {:ok, _, binary} = :compile.forms(forms, [:binary])
    files = Map.put(files(release()), "lib/counter-0.2.0/ebin/loops.beam", binary)
    {:ok, c} = Analyzer.analyze(input(files))

    assert %{name: "fn 0 in run/1", attributes: %{"kind" => "anonymous"}} =
             by_key(c, "function", "loops#-run/1-Loop/1-0-/2")
  end

  test "gives steps of a macro no line, keeps the source, and has no path of the build" do
    files =
      compiled(
        """
        defmodule Greeter.Server do
          use GenServer
          def init(x), do: {:ok, String.trim(x)}
          def where, do: log({__ENV__.file, __DIR__, "/var/log/greeter"})
          def log(x), do: IO.inspect(x)
          defmacro twice(x), do: Enum.map([x, x], fn y -> y end)
          def __mix_recompile__?, do: File.exists?(__DIR__)
          defmodule Part do
            @behaviour __MODULE__
            @callback part() :: atom()
            def part, do: :ok
          end
        end
        """,
        "lib/greeter/web/server.ex"
      )

    {:ok, c} = Analyzer.analyze(input(Map.merge(files(release()), files)))

    unit = by_key(c, "unit", "Greeter.Server")
    assert unit.attributes["source_file"] == "lib/greeter/web/server.ex"

    # `use GenServer` on line 2 adds it, with steps of gen_server.ex.
    child_spec = by_key(c, "function", "Greeter.Server#child_spec/1")
    assert child_spec.attributes["line"] == 2

    for function <- c.elements,
        function.parent == unit.id,
        %{"line" => line} <- get_in(function.attributes, ["control_flow", "nodes"]) || [],
        do: assert(line <= 13)

    where = by_key(c, "function", "Greeter.Server#where/0")
    [%{"from" => [paths]}] = for %{"kind" => "call"} = n <- nodes(where), do: n

    assert paths == %{
             "constant" =>
               ~S({"lib/greeter/web/server.ex", "lib/greeter/web", "/var/log/greeter"})
           }

    compile_time =
      for f <- c.elements,
          f.parent == unit.id,
          f.attributes["compile_time"],
          do: f.attributes["name"]

    assert Enum.sort(compile_time) == ["-MACRO-twice/2-fun-0-", "__mix_recompile__?", "twice"]

    part = by_key(c, "function", "Greeter.Server.Part#part/0")
    refute Enum.any?(c.links, &(&1.from == part.id and &1.to == part.id))
  end

  defp nodes(function), do: function.attributes["control_flow"]["nodes"]

  test "tells native records and the functions that macros write" do
    figures = File.read!(Path.join(@versions, "otp-29/figures.beam"))
    orders = File.read!(Path.join(@versions, "elixir-1.16-24/Elixir.Orders.beam"))

    files =
      Map.merge(files(release()), %{
        "lib/counter-0.2.0/ebin/figures.beam" => figures,
        "lib/greeter-0.1.0/ebin/Elixir.Orders.beam" => orders
      })

    {:ok, c} = Analyzer.analyze(input(files))

    assert %{"features" => ["maybe_expr"], "records" => [circle, box]} =
             by_key(c, "unit", "figures").attributes

    assert circle == %{
             "name" => "circle",
             "access" => ["public"],
             "fields" => [
               %{"name" => "radius", "access" => ["public"]},
               %{"name" => "name", "access" => ["public"]}
             ]
           }

    assert %{"name" => "box", "access" => ["private"]} = box

    generated = fn module ->
      for %{type: "function", key: key} = f <- c.elements,
          String.starts_with?(key, module <> "#"),
          f.attributes["generated"],
          do: f.name
    end

    assert Enum.sort(generated.("Orders")) ==
             ~w(__struct__/0 __struct__/1 child_spec/1 code_change/3 handle_call/3 handle_cast/2
                handle_info/2 terminate/2)

    assert generated.("figures") == []

    # `fun.(x)` in place/2 and safe/1.
    assert ("the map lacks calls of a function that is a value, such as fun.(x): " <>
              "2 in 2 functions, such as Orders#place/2") in Enum.map(c.diagnostics, & &1.message)
  end

  test "tells optional applications, and that there is a cookie" do
    app = "lib/greeter-0.1.0/ebin/greeter.app"
    files = files(release())

    optional =
      String.replace(
        files[app],
        "{applications",
        "{optional_applications, [counter, absent]}, {applications"
      )

    {:ok, c} =
      Analyzer.analyze(input(Map.merge(files, %{app => optional, "releases/COOKIE" => ""})))

    greeter = by_key(c, "library", "path:lib/greeter-0.1.0")
    counter = by_key(c, "library", "path:lib/counter-0.2.0")
    assert greeter.attributes["optional_applications"] == ["absent", "counter"]

    assert [%{"optional" => true}] =
             for(%{type: "depends_on"} = l <- c.links, l.to == counter.id, do: l.attributes)

    assert by_key(c, "artifact", "artifact").attributes["cookie"] == "releases/COOKIE"
  end

  test "reads a protocol as the release runs it" do
    name = "Elixir.Greeter.Size.beam"

    consolidated =
      compiled(
        """
        defmodule Greeter.Size do
          def size(_), do: 1
          def consolidated, do: true
        end
        """,
        "lib/greeter.ex"
      )["lib/greeter-0.1.0/ebin/" <> name]

    for {version, there?} <- [{"0.1.0", true}, {"0.0.9", false}] do
      files = Map.put(files(release()), "releases/#{version}/consolidated/#{name}", consolidated)
      {:ok, c} = Analyzer.analyze(input(files))
      assert by_key(c, "function", "Greeter.Size#consolidated/0") != nil == there?
      assert [%{code: :no_source_code}] = c.diagnostics
    end
  end

  defp chunk_form({:dot, _} = dot, acc), do: {:cont, Enum.reverse([dot | acc]), []}
  defp chunk_form(token, acc), do: {:cont, [token | acc]}

  test "maps the callbacks of behaviours and links the functions that implement them" do
    {:ok, c} = Analyzer.analyze(input())
    keys = Map.new(c.elements, &{&1.id, &1.key})

    assert by_key(c, "function", "Greeter#greet/1").attributes == %{
             "kind" => "callback",
             "name" => "greet",
             "arity" => 1,
             "access" => ["public"]
           }

    assert by_key(c, "function", "Greeter#behaviour_info/1") == nil

    # A protocol's function has code: its implementations override it.
    # Erlang/OTP's gen_server is not in the map.
    links =
      for l <- c.links,
          l.type in ["implements", "overrides"],
          do: {l.type, keys[l.from], keys[l.to]}

    assert Enum.sort(links) == [
             {"implements", "Greeter.Hello#greet/1", "Greeter#greet/1"},
             {"overrides", "Greeter.Size.List#size/1", "Greeter.Size#size/1"}
           ]
  end

  test "makes a component of each module with a behaviour of an OTP process or of the release" do
    {:ok, c} = Analyzer.analyze(input())
    artifact = by_key(c, "artifact", "artifact")
    by_id = Map.new(c.elements, &{&1.id, &1})

    components =
      for %Element{type: "component"} = e <- c.elements,
          do: {e.key, e.name, e.parent == artifact.id, e.layers, e.attributes}

    # Exception, a behaviour of Elixir, makes no component of Greeter.Failure.
    assert Enum.sort(components) == [
             {"Greeter.Hello", "Greeter.Hello", true, ["otp"],
              %{"framework" => "beam", "stereotypes" => ["greeter"], "behaviours" => ["Greeter"]}},
             {"counter_server", "counter_server", true, ["otp"],
              %{
                "framework" => "beam",
                "stereotypes" => ["gen_server"],
                "behaviours" => ["gen_server"]
              }}
           ]

    represents =
      for l <- c.links,
          l.type == "represents",
          do: {by_id[l.from].key, by_id[l.to].type, by_id[l.to].key}

    assert Enum.sort(represents) == [
             {"Greeter.Hello", "unit", "Greeter.Hello"},
             {"counter_server", "unit", "counter_server"}
           ]
  end

  test "gives each function with code its control flow, its calls naming function keys" do
    {:ok, c} = Analyzer.analyze(input())
    flow = fn key -> by_key(c, "function", key).attributes["control_flow"] end
    calls = fn key -> for %{"kind" => "call"} = n <- flow.(key)["nodes"], do: n end

    assert [
             %{"method" => "Greeter.Hello#-greet_all/1-fun-0-/1", "lambda" => true},
             %{"method" => "Enum#map/2"}
           ] = calls.("Greeter.Hello#greet_all/1")

    assert [%{"method" => "counter_server#start_link/0"}] =
             calls.("Greeter.Hello#start_counter/0")

    assert %{"truncated" => false, "regions" => []} = flow.("Greeter.Hello#greet/1")
    # A macro has its control flow too.
    assert is_map(flow.("Greeter.Hello#shout/1"))

    {:ok, without} = Analyzer.analyze(%{input() | options: %{"control_flow" => false}})
    refute Enum.any?(without.elements, &Map.has_key?(&1.attributes, "control_flow"))
  end

  test "reads modules into namespaces of their library, with their functions" do
    {:ok, c} = Analyzer.analyze(input())

    hello = by_key(c, "unit", "Greeter.Hello")
    namespace = Enum.find(c.elements, &(&1.id == hello.parent))
    assert namespace.key == "greeter/Greeter"
    assert namespace.parent == by_key(c, "library", "path:lib/greeter-0.1.0").id

    assert hello.attributes == %{
             "kind" => "module",
             "behaviours" => ["Greeter"],
             "source_file" => "lib/greeter.ex"
           }

    functions =
      for e <- c.elements,
          e.parent == hello.id,
          do: {e.key, e.attributes["kind"], e.attributes["access"]}

    assert Enum.sort(functions) == [
             {"Greeter.Hello#-greet_all/1-fun-0-/1", "anonymous", ["private", "synthetic"]},
             {"Greeter.Hello#default_name/0", "function", ["public"]},
             {"Greeter.Hello#greet/1", "function", ["public"]},
             {"Greeter.Hello#greet_all/1", "function", ["public"]},
             {"Greeter.Hello#http/0", "function", ["public"]},
             {"Greeter.Hello#secret/0", "function", ["private"]},
             {"Greeter.Hello#shout/1", "macro", ["public"]},
             {"Greeter.Hello#start_counter/0", "function", ["public"]},
             {"Greeter.Hello#uses_secret/0", "function", ["public"]}
           ]

    assert by_key(c, "function", "Greeter.Hello#greet/1").attributes["line"] == 17

    assert by_key(c, "function", "Greeter.Hello#-greet_all/1-fun-0-/1").name ==
             "fn 0 in greet_all/1"

    kinds = for e <- c.elements, e.type == "unit", into: %{}, do: {e.key, e.attributes["kind"]}

    assert kinds == %{
             "Greeter" => "behaviour",
             "Greeter.Banner" => "module",
             "Greeter.Hello" => "module",
             "Greeter.Point" => "struct",
             "Greeter.Failure" => "exception",
             "Greeter.Size" => "protocol",
             "Greeter.Size.List" => "implementation",
             "Greeter.Store" => "module",
             "counter_server" => "module"
           }

    server = by_key(c, "unit", "counter_server")
    assert server.layers == ["erlang"]
    assert Enum.find(c.elements, &(&1.id == server.parent)).key == "counter/(default namespace)"
    assert [%{code: :no_source_code}] = c.diagnostics
  end

  test "gives the same result whatever the order of the items" do
    base = input(files(release()), code())
    {:ok, expected} = Analyzer.analyze(base)

    for order <- [&Enum.reverse/1, &rotate(&1, 3), &rotate(&1, 7)] do
      sources = for source <- order.(base.sources), do: %{source | items: order.(source.items)}
      {:ok, other} = Analyzer.analyze(%{base | sources: sources})

      assert canonical(other) == canonical(expected)
    end
  end

  defp rotate(list, n), do: Enum.drop(list, n) ++ Enum.take(list, n)

  test "reports broken files as warnings and analyzes the rest" do
    files =
      files(release())
      |> Map.put("lib/greeter-0.1.0/ebin/Elixir.Greeter.Point.beam", "not a BEAM file")
      |> Map.put("lib/counter-0.2.0/ebin/counter.app", "{application, counter")
      |> Map.put(
        "lib/greeter-0.1.0/ebin/Elixir.Extra.beam",
        File.read!(Path.join(release(), "lib/greeter-0.1.0/ebin/Elixir.Greeter.Hello.beam"))
      )

    {:ok, c} = Analyzer.analyze(input(files))

    assert Enum.map(
             Enum.sort_by(c.diagnostics, & &1.location["item"]),
             &{&1.code, &1.location["item"]}
           ) == [
             {:no_source_code, nil},
             {:unreadable_application, "lib/counter-0.2.0/ebin/counter.app"},
             {:duplicate_module, "lib/greeter-0.1.0/ebin/Elixir.Greeter.Hello.beam"},
             {:unreadable_module, "lib/greeter-0.1.0/ebin/Elixir.Greeter.Point.beam"}
           ]

    assert by_key(c, "unit", "Greeter.Hello")
    refute by_key(c, "library", "path:lib/counter-0.2.0")
  end

  test "turns the JSON schemas that applications ship in priv/ into data types" do
    schema = ~S"""
    {"$schema": "https://json-schema.org/draft/2020-12/schema",
     "$id": "https://example.com/order.schema.json",
     "title": "Order",
     "type": "object",
     "required": ["id", "lines"],
     "properties": {
       "version": {"const": "1.0"},
       "id": {"$ref": "#/$defs/id"},
       "lines": {"type": "array", "items": {"$ref": "#/$defs/line"}},
       "state": {"enum": ["open", "paid"]},
       "note": {"type": ["string", "null"]},
       "extra": {"oneOf": [{"type": "integer"}, {"$ref": "#/$defs/id"}]},
       "any": {}
     },
     "$defs": {
       "id": {"type": "string", "pattern": "^[a-z]+$"},
       "line": {"type": "object", "properties": {
         "sku": {"type": "string"},
         "tags": {"type": "array", "items": {"enum": ["gift", "fragile"]}}}},
       "currency": {"enum": ["EUR", "USD", 1]}
     }}
    """

    files =
      files(release())
      |> Map.put("lib/greeter-0.1.0/priv/schemas/order.schema.json", schema)
      |> Map.put("lib/greeter-0.1.0/priv/data.json", ~s({"$schema": "http://example.com/x"}))
      |> Map.put("lib/greeter-0.1.0/priv/plain.json", ~s({"a": 1}))
      |> Map.put("lib/greeter-0.1.0/priv/broken.json", ~s({"$schema": ))
      |> Map.put("lib/kernel-11.0.5/priv/otp.json", schema)

    {:ok, c} = Analyzer.analyze(input(files))
    base = "json_schema https://example.com/order.schema.json"
    types = for e <- c.elements, e.type == "data_type", String.starts_with?(e.key, base), do: e

    assert for(t <- types, do: {t.key, t.name}) == [
             {base, "Order"},
             {base <> "#/properties/state", "state"},
             {base <> "#/$defs/line", "line"},
             {base <> "#/$defs/line/properties/tags/items", "tags"},
             {base <> "#/$defs/currency", "currency"}
           ]

    greeter = by_key(c, "library", "path:lib/greeter-0.1.0")
    assert Enum.all?(types, &(&1.parent == greeter.id and &1.layers == ["json_schema"]))

    [order | _] = types

    assert order.attributes["json_schema"] == %{
             "file" => "priv/schemas/order.schema.json",
             "kind" => "object",
             "fields" => [
               %{"name" => "version", "type" => ~s("1.0"), "label" => "optional"},
               %{"name" => "id", "type" => "id", "label" => "required"},
               %{
                 "name" => "lines",
                 "type" => "line",
                 "label" => "repeated",
                 "ref" => "https://example.com/order.schema.json#/$defs/line"
               },
               %{
                 "name" => "state",
                 "type" => "state",
                 "label" => "optional",
                 "ref" => "https://example.com/order.schema.json#/properties/state"
               },
               %{"name" => "note", "type" => "string | null", "label" => "optional"},
               %{"name" => "extra", "type" => "integer | id", "label" => "optional"},
               %{"name" => "any", "type" => "any", "label" => "optional"}
             ]
           }

    assert by_key(c, "data_type", base <> "#/$defs/currency").attributes["json_schema"][
             "values"
           ] == [%{"name" => "EUR"}, %{"name" => "USD"}, %{"name" => "1"}]

    assert for(d <- c.diagnostics, d.code == :unreadable_schema, do: d.location["item"]) == [
             "lib/greeter-0.1.0/priv/broken.json"
           ]
  end

  test "names a schema without $id by its file, and a schema without title too" do
    schema = ~s({"$schema": "http://json-schema.org/draft-07/schema#", "type": "object",
                 "properties": {"a": {"type": "string"}}})

    files = Map.put(files(release()), "lib/greeter-0.1.0/priv/a.json", schema)
    {:ok, c} = Analyzer.analyze(input(files))

    assert %{name: "a.json"} = by_key(c, "data_type", "json_schema greeter/priv/a.json")
  end

  test "turns the files of priv/ into resource files, which the modules that embed them read" do
    files = Map.put(files(release()), "lib/kernel-11.0.5/priv/lib/native.so", "native")
    {:ok, c} = Analyzer.analyze(input(files))
    greeter = by_key(c, "library", "path:lib/greeter-0.1.0")

    assert for(e <- c.elements, e.type == "resource_file", do: {e.key, e.name, e.parent}) == [
             {"greeter/priv/banner.txt", "priv/banner.txt", greeter.id},
             {"greeter/priv/schemas/greeting.schema.json", "priv/schemas/greeting.schema.json",
              greeter.id}
           ]

    banner = by_key(c, "resource_file", "greeter/priv/banner.txt")
    bytes = files["lib/greeter-0.1.0/priv/banner.txt"]
    assert banner.layers == ["resources"]

    assert banner.attributes == %{
             "path" => "lib/greeter-0.1.0/priv/banner.txt",
             "size" => byte_size(bytes),
             "sha256" => SdmapSpec.Id.digest(bytes),
             "media_type" => "text/plain"
           }

    assert for(l <- c.links, l.type == "reads_resource", do: {l.from, l.to, l.attributes}) == [
             {by_key(c, "unit", "Greeter.Banner").id, banner.id, %{"compile_time" => true}}
           ]
  end

  test "links only the files below priv/ of the module's own application" do
    banner = Element.new("resource_file", "app", "greeter/priv/banner.txt")
    counter = %{name: "counter"}
    greeter = %{name: "greeter"}

    module = fn name, paths ->
      %SdmapBeam.Module{
        name: name,
        language: :elixir,
        kind: "module",
        behaviours: [],
        functions: [],
        external_resources: paths
      }
    end

    modules = [
      {greeter,
       module.("A", [
         "/build/greeter/lib/../priv/banner.txt",
         "/build/greeter/lib/a.ex",
         "priv/missing.txt"
       ])},
      {counter, module.("B", ["/build/greeter/priv/banner.txt"])}
    ]

    assert [%Link{type: "reads_resource", to: to, attributes: %{"compile_time" => true}}] =
             SdmapBeamAnalyzer.Resources.links(modules, [banner], "app")

    assert to == banner.id
  end

  test "reports a release without applications" do
    assert {:ok, c} = Analyzer.analyze(input(%{"releases/start_erl.data" => "17.1.3 0.1.0\n"}))
    assert [%{code: :no_applications}] = c.diagnostics
    assert [%{type: "artifact", name: "release 0.1.0"}] = c.elements
  end

  test "has the option control_flow and applies to otp_release sources" do
    assert Analyzer.validate_options(%{}) == :ok
    assert Analyzer.validate_options(%{"control_flow" => false}) == :ok

    assert Analyzer.validate_options(%{"x" => 1, "control_flow" => "no"}) ==
             {:error,
              [
                {"/control_flow", "must be true or false"},
                {"/x", "is not an option of the beam analyzer"}
              ]}

    assert Analyzer.applies?(input())
  end
end
