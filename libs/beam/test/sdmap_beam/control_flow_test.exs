# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.ControlFlowTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapBeam.{Atoms, Chunks, Code, ControlFlow}

  # The golden file holds the graphs of the functions of this source as
  # the compiler of the pinned Erlang/OTP and Elixir (.tool-versions)
  # builds them; a new compiler may change them.
  @golden Path.expand("../golden/control-flow.txt", __DIR__)

  @source """
  defmodule SdmapBeamFlowTest.Flows do
    def kind(x) do
      case x do
        :ok -> a()
        :error -> b()
        {:ok, v} -> c(v)
        _ -> nil
      end
    end

    def clauses(:a, y), do: a() + y
    def clauses(%{k: v}, _), do: b(v)
    def clauses(x, y) when is_integer(x) and x > 3, do: c(y)

    def fetch_both(m) do
      with {:ok, a} <- fetch(m), {:ok, b} <- fetch(a) do
        c(b)
      else
        :error -> nil
      end
    end

    def sign(x) do
      cond do
        x > 10 -> a()
        x < 0 -> b()
        true -> 0
      end
    end

    def choose(x), do: if(x, do: a(), else: b())

    def guarded(x) do
      try do
        a(x)
      rescue
        e in ArgumentError -> b(e)
      after
        c(1)
      end
    end

    def wait do
      receive do
        {:msg, m} -> a(m)
      after
        100 -> b()
      end
    end

    def double(list), do: Enum.map(list, fn x -> x * 2 end)

    def walk([]), do: :done
    def walk([h | t]), do: (a(h); walk(t))

    def fail(x), do: raise(ArgumentError, "bad \#{x}")

    def notify(pid), do: send(pid, :hi)

    def idle(server, t) do
      if Map.fetch!(server, :s).idle >= t * 60, do: a(), else: b()
    end

    def must(m) do
      {:ok, v} = fetch(m)
      c(v)
    end

    def dispatch(module, x) do
      module.check(x)
      module.run(x)
    end

    defp a(_ \\\\ 1), do: 1
    defp b(_ \\\\ 1), do: 2
    defp c(_), do: 3
    defp fetch(m), do: Map.fetch(m, :k)
  end
  """

  @erlang """
  -module(sdmap_beam_flow_test).
  -export([kind/1, dispatch/1]).
  kind(ok) -> one();
  kind(X) when X > 3 -> two();
  kind(_) -> nil.
  dispatch(M) -> M:start(), M:stop(1).
  one() -> 1.
  two() -> 2.
  """

  @kept ~w(Attr Line Type AtU8 Code StrT ImpT ExpT FunT LitT)c

  setup_all do
    [{_, binary}] = Elixir.Code.compile_string(@source, "lib/flows.ex")
    %{elixir: strip(binary), erlang: strip(compile_erlang(@erlang))}
  end

  defp strip(binary) do
    {:ok, _, chunks} = :beam_lib.all_chunks(binary)
    {:ok, stripped} = :beam_lib.build_module(for {id, _} = c <- chunks, id in @kept, do: c)
    stripped
  end

  defp compile_erlang(source) do
    {:ok, tokens, _} = :erl_scan.string(String.to_charlist(source))

    forms =
      tokens
      |> Enum.chunk_while([], &chunk_form/2, &{:cont, &1})
      |> Enum.map(fn form ->
        {:ok, f} = :erl_parse.parse_form(form)
        f
      end)

    {:ok, _, binary} = :compile.forms(forms, [:binary, :return_errors])
    binary
  end

  defp chunk_form({:dot, _} = dot, acc), do: {:cont, Enum.reverse([dot | acc]), []}
  defp chunk_form(token, acc), do: {:cont, [token | acc]}

  defp flows(binary, language) do
    {:ok, chunks} = Chunks.read(binary)
    {:ok, atoms} = Atoms.read(chunks)
    {:ok, functions} = Code.read(chunks, atoms, control_flow: language)
    Map.new(functions, &{"#{&1.name}/#{&1.arity}", &1.control_flow})
  end

  # The graph as text, one line per node, edge and region.
  defp text(name, flow) do
    nodes =
      flow["nodes"]
      |> Enum.with_index()
      |> Enum.map(fn {n, i} ->
        attrs =
          n
          |> Map.delete("kind")
          |> Enum.sort()
          |> Enum.map_join(" ", fn
            {"call", call} -> "call=#{call |> Tuple.to_list() |> Enum.join(":")}"
            {k, v} -> "#{k}=#{v}"
          end)

        "  #{i} #{n["kind"]} #{attrs}"
      end)

    edges = Enum.map(flow["edges"], &"  #{&1["from"]} -> #{&1["to"]} #{&1["guard"]}")

    regions =
      Enum.map(
        flow["regions"],
        &"  region #{inspect(&1["nodes"])} -> #{&1["handler"]} #{&1["exception"]}"
      )

    ["#{name} truncated=#{flow["truncated"]}" | nodes ++ edges ++ regions]
    |> Enum.map_join("\n", &String.trim_trailing/1)
    |> Kernel.<>("\n")
  end

  defp kinds(flow), do: Enum.map(flow["nodes"], & &1["kind"])

  defp decisions(flow), do: for(%{"kind" => "decision"} = d <- flow["nodes"], do: d)

  defp guards(flow), do: flow["edges"] |> Enum.map(& &1["guard"]) |> Enum.reject(&is_nil/1)

  test "matches the golden file", %{elixir: binary} do
    actual =
      flows(binary, :elixir)
      |> Enum.reject(fn {name, _} -> name =~ ~r/^(__info__|module_info)/ end)
      |> Enum.sort()
      |> Enum.map_join("\n", fn {name, flow} -> text(name, flow) end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "the control flow changed; run SDMAP_UPDATE_GOLDEN=1 mix test to accept it"
  end

  test "a case on constants is one decision with a way per value", %{elixir: binary} do
    flow = flows(binary, :elixir)["kind/1"]

    assert Enum.map(decisions(flow), & &1["condition"]) == [
             "is_tuple(arg1)",
             "match?({:ok, _}, arg1)",
             "arg1"
           ]

    assert Enum.sort(guards(flow)) ==
             ["case :error", "case :ok", "default", "false", "false", "true", "true"]
  end

  test "names the tests of clauses on the arguments; no clause matching raises",
       %{elixir: binary} do
    flow = flows(binary, :elixir)["clauses/2"]

    assert Enum.map(decisions(flow), & &1["condition"]) ==
             [
               "is_map(arg1)",
               "match?(%{k: _}, arg1)",
               "arg1 == :a",
               "is_integer(arg1) and arg1 >= 4"
             ]

    # The guard of the last clause fails to `function_clause`.
    assert [%{"error" => "FunctionClauseError"}] =
             for(%{"kind" => "throw"} = n <- flow["nodes"], do: n)

    assert Enum.count(kinds(flow), &(&1 == "return")) == 3
  end

  test "a match that fails raises the error the compiler adds", %{elixir: binary} do
    flow = flows(binary, :elixir)["must/1"]
    assert %{"error" => "MatchError"} = Enum.find(flow["nodes"], &(&1["kind"] == "throw"))
    # The compiler knows that `fetch/1` returns `:error` or `{:ok, v}`.
    assert ["is_tuple(fetch(…))"] = Enum.map(decisions(flow), & &1["condition"])
  end

  test "names results of calls, fields and operators; Elixir's way for a field of no map is left out",
       %{elixir: binary} do
    flow = flows(binary, :elixir)["idle/2"]

    assert Enum.map(decisions(flow), & &1["condition"]) == [
             "Map.fetch!(arg1, :s).idle >= (arg2 * 60)"
           ]

    refute Enum.any?(flow["nodes"], &match?(%{"call" => {:remote, "elixir_erl_pass", _, _}}, &1))
  end

  test "calls have the line the file records; tail calls only where it records one",
       %{elixir: binary} do
    flows = flows(binary, :elixir)
    assert [%{"line" => _}, %{}] = for(%{"kind" => "call"} = n <- flows["must/1"]["nodes"], do: n)
    refute Map.has_key?(Enum.at(flows["must/1"]["nodes"], 2), "line")
    assert Enum.all?(decisions(flows["kind/1"]), &(not Map.has_key?(&1, "line")))
  end

  test "a comparison with a constant names the argument", %{elixir: binary} do
    flow = flows(binary, :elixir)["sign/1"]
    assert Enum.map(decisions(flow), & &1["condition"]) == ["arg1 > 10", "arg1 < 0"]
  end

  test "a tail call is a call and a return; recursion calls the function itself",
       %{elixir: binary} do
    flow = flows(binary, :elixir)["walk/1"]
    calls = for %{"kind" => "call"} = n <- flow["nodes"], do: n["call"]
    assert calls == [{:local, "a", 1}, {:local, "walk", 1}]
    assert kinds(flow) |> Enum.chunk_every(2, 1) |> Enum.member?(["call", "return"])
  end

  test "an anonymous function is a call of its body, marked lambda", %{elixir: binary} do
    flow = flows(binary, :elixir)["double/1"]

    assert [
             %{"kind" => "initial"},
             %{"kind" => "call", "call" => {:fun, "-double/1-fun-0-", 1}, "lambda" => true},
             %{"kind" => "call", "call" => {:remote, "Elixir.Enum", "map", 2}},
             %{"kind" => "return"},
             %{"kind" => "final"}
           ] = flow["nodes"]
  end

  test "raise is a throw, send a send", %{elixir: binary} do
    flows = flows(binary, :elixir)
    assert List.last(kinds(flows["fail/1"]), 2) == "final"
    assert "throw" in kinds(flows["fail/1"])
    # The interpolation's test whether the value is a text is no decision.
    refute "decision" in kinds(flows["fail/1"])
    refute "return" in kinds(flows["fail/1"])

    assert ["initial", "send", "return", "final"] = kinds(flows["notify/1"])
  end

  test "try protects its body with a region, its handler reached by exceptions",
       %{elixir: binary} do
    flow = flows(binary, :elixir)["guarded/1"]
    [inner, outer] = flow["regions"]
    nodes = List.to_tuple(flow["nodes"])

    # rescue: the call of a/1; after: the call and the rescue code.
    assert [n] = inner["nodes"]
    assert elem(nodes, n)["call"] == {:local, "a", 1}
    assert n in outer["nodes"] and length(outer["nodes"]) > 1
    assert Enum.all?([inner, outer], &(&1["exception"] == "any"))
    assert elem(nodes, outer["handler"])["call"] == {:local, "c", 1}
  end

  test "receive is a loop: a merge, then the receive with its message and its after",
       %{elixir: binary} do
    flow = flows(binary, :elixir)["wait/0"]
    assert ["initial", "merge", "receive", "decision" | _] = kinds(flow)

    assert ["after 100", "message"] =
             for(%{"from" => 2, "guard" => g} <- flow["edges"], do: g) |> Enum.sort()

    assert [%{"condition" => "match?({:msg, _}, message)"}] = decisions(flow)
    # A message that does not match waits for the next.
    assert %{"from" => 3, "to" => 1, "guard" => "false"} in flow["edges"]
  end

  test "writes conditions in Erlang's notation for Erlang modules", %{erlang: binary} do
    flow = flows(binary, :erlang)["kind/1"]
    assert Enum.map(decisions(flow), & &1["condition"]) == ["Arg1 =:= ok", "Arg1 > 3"]
  end

  test "a call on a module known only at run time is a call of the function it names",
       %{elixir: elixir, erlang: erlang} do
    for {binary, language, first, last} <- [
          {elixir, :elixir, {:dynamic, "check", 1}, {:dynamic, "run", 1}},
          {erlang, :erlang, {:dynamic, "start", 0}, {:dynamic, "stop", 1}}
        ] do
      flow = flows(binary, language)["dispatch/#{if language == :elixir, do: 2, else: 1}"]

      # The second is a tail call: a call and a return.
      assert [
               %{"kind" => "initial"},
               %{"kind" => "call", "call" => ^first},
               %{"kind" => "call", "call" => ^last},
               %{"kind" => "return"},
               %{"kind" => "final"}
             ] = flow["nodes"]
    end
  end

  test "writes atoms as the language does" do
    assert ControlFlow.atom_text("ok", %{language: :elixir}) == ":ok"
    assert ControlFlow.atom_text("nil", %{language: :elixir}) == "nil"
    assert ControlFlow.atom_text("Elixir.Foo.Bar", %{language: :elixir}) == "Foo.Bar"
    assert ControlFlow.atom_text("with space", %{language: :elixir}) == ~S(:"with space")
    assert ControlFlow.atom_text("ok", %{language: :erlang}) == "ok"
    assert ControlFlow.atom_text("Elixir.Foo", %{language: :erlang}) == "'Elixir.Foo'"
    assert ControlFlow.atom_text("case", %{language: :erlang}) == "'case'"
  end

  test "cuts the graph after 500 nodes" do
    calls = Enum.map_join(1..600, "\n", &"    :erlang.put(:k, #{&1})\n    Map.new()")

    source = """
    defmodule SdmapBeamFlowTest.Huge do
      def huge do
    #{calls}
      end
    end
    """

    [{_, binary}] = Elixir.Code.compile_string(source, "lib/huge.ex")
    flow = flows(strip(binary), :elixir)["huge/0"]

    assert flow["truncated"]
    assert length(flow["nodes"]) == 500
    assert Enum.all?(flow["edges"], &(&1["from"] < 500 and &1["to"] < 500))
  end

  test "a jump to a label the function does not have is malformed" do
    ctx = %{
      atoms: {},
      imports: {},
      funs: {},
      labels: %{},
      lines: {},
      clause: 1,
      line: nil,
      arity: 0,
      language: :elixir
    }

    assert ControlFlow.build([{1, [{0, 2}]}, {61, [{5, 99}]}], ctx) == {:error, :malformed}
    assert {:ok, %{"truncated" => false}} = ControlFlow.build([{1, [{0, 2}]}, {19, []}], ctx)
  end

  property "never raises on a damaged Code chunk, and gives the same graph twice",
           %{elixir: binary} do
    {:ok, chunks} = Chunks.read(binary)
    {:ok, atoms} = Atoms.read(chunks)
    code = chunks["Code"]

    check all(at <- integer(0..(byte_size(code) - 1)), byte <- integer(0..255)) do
      <<before::binary-size(^at), _, rest::binary>> = code
      damaged = %{chunks | "Code" => before <> <<byte>> <> rest}
      result = Code.read(damaged, atoms, control_flow: :elixir)
      assert match?({:ok, _}, result) or match?({:error, _}, result)
      assert result == Code.read(damaged, atoms, control_flow: :elixir)
    end
  end
end
