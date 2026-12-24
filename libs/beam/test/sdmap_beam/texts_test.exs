# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.TextsTest do
  use ExUnit.Case, async: true

  alias SdmapBeam.{Atoms, Chunks, Code, Texts}

  doctest SdmapBeam.Texts

  @source ~S'''
  defmodule SdmapBeamTextsTest.Paths do
    def joined(root), do: File.read(Path.join(root, "sdmap.json"))
    def listed(root), do: File.read!(Path.join([root, "bin", "sdmap"]))
    def interpolated(dir, n), do: File.write("#{dir}/output-#{n}.json", "x")
    def env, do: System.get_env("COLUMNS", "80")
    def other, do: :ok
  end
  '''

  @erlang ~c"""
  -module(sdmap_beam_texts_test).
  -export([path/1]).
  path(Dir) -> file:read_file(filename:join([Dir, "priv", "a.cfg"])).
  """

  setup_all do
    [{_, binary}] = Elixir.Code.compile_string(@source, "lib/paths.ex")
    {:ok, tokens, _} = :erl_scan.string(@erlang)
    forms = for f <- split(tokens), do: elem(:erl_parse.parse_form(f), 1)
    {:ok, _, erlang} = :compile.forms(forms, [:binary])
    %{elixir: binary, erlang: erlang}
  end

  defp split(tokens) do
    tokens
    |> Enum.chunk_while(
      [],
      fn
        {:dot, _} = dot, acc -> {:cont, Enum.reverse([dot | acc]), []}
        token, acc -> {:cont, [token | acc]}
      end,
      &{:cont, &1}
    )
  end

  defp read(binary, language, opts) do
    {:ok, chunks} = Chunks.read(binary)
    {:ok, atoms} = Atoms.read(chunks)
    {:ok, functions} = Code.read(chunks, atoms, [control_flow: language] ++ opts)
    Map.new(functions, &{"#{&1.name}/#{&1.arity}", &1[:control_flow]})
  end

  defp calls(flow, name) do
    for %{"kind" => "call", "call" => {:remote, _, ^name, _}} = n <- flow["nodes"], do: n["from"]
  end

  test "with texts, the data flow holds strings, the parts of binaries and lists in order",
       %{elixir: binary} do
    flows = read(binary, :elixir, texts: true)

    assert [[%{"parameter" => 0}, %{"text" => "sdmap.json"}]] = calls(flows["joined/1"], "join")

    assert [[%{"list" => [%{"parameter" => 0}, %{"text" => "bin"}, %{"text" => "sdmap"}]}]] =
             calls(flows["listed/1"], "join")

    assert [[%{"concat" => [_dir, %{"text" => "/output-"}, _n, %{"text" => ".json"}]}, _]] =
             calls(flows["interpolated/2"], "write")

    assert [[%{"text" => "COLUMNS"}, %{"text" => "80"}]] = calls(flows["env/0"], "get_env")
  end

  test "without texts, strings are constants as the language writes them", %{elixir: binary} do
    flows = read(binary, :elixir, [])

    assert [[%{"constant" => ~S("COLUMNS")}, %{"constant" => ~S("80")}]] =
             calls(flows["env/0"], "get_env")
  end

  test "Erlang strings are texts", %{erlang: binary} do
    flows = read(binary, :erlang, texts: true)

    assert [[%{"list" => [%{"parameter" => 0}, %{"text" => "priv"}, %{"text" => "a.cfg"}]}]] =
             calls(flows["path/1"], "join")
  end

  test "only builds the control flows of the functions named", %{elixir: binary} do
    flows = read(binary, :elixir, only: [{"env", 0}])
    assert flows["env/0"] != nil
    assert flows["other/0"] == nil
    assert Map.has_key?(flows, "other/0")
  end

  test "parts follow the data flow into the calls that build texts", %{elixir: binary} do
    flow = read(binary, :elixir, texts: true)["joined/1"]
    [[path]] = calls(flow, "read")

    join = fn %{"call" => {:remote, _, "join", 2}, "from" => [a, b]}, parts ->
      Texts.concat([parts.(a), [[{:text, "/"}]], parts.(b)])
    end

    assert Texts.parts(path, flow["nodes"], join) == [
             [{:parameter, 0}, {:text, "/sdmap.json"}]
           ]

    assert Texts.parts(path, flow["nodes"], fn _, _ -> nil end) == [[:unknown]]
  end

  test "trace stops at the depth and in loops of callers" do
    callers = fn
      :a, 0 -> [{:b, [{:parameter, 0}, {:text, "/x"}]}]
      :b, 0 -> [{:a, [{:parameter, 0}]}, {:c, [{:parameter, 0}]}]
      :c, 0 -> [{:d, [{:text, "/c"}]}]
    end

    assert Texts.trace(:a, [{:parameter, 0}], callers, 3) == [[{:text, "/c/x"}]]
    assert Texts.trace(:a, [{:parameter, 0}], callers, 2) == [[:unknown, {:text, "/x"}]]
  end

  test "the number of texts is bounded" do
    many = %{"one_of" => for(i <- 1..100, do: %{"text" => "#{i}"})}
    value = %{"concat" => [many, many]}
    assert length(Texts.parts(value, [], fn _, _ -> nil end)) == Texts.max_texts() + 1
  end
end
