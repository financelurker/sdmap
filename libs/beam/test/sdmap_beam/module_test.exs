# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.ModuleTest do
  use ExUnit.Case, async: true

  doctest SdmapBeam.Module

  alias SdmapBeam.Module

  @source """
  defmodule SdmapBeamTest.Greeter do
    @callback greet(String.t()) :: String.t()
  end

  defmodule SdmapBeamTest.Hello do
    @behaviour SdmapBeamTest.Greeter
    @impl true
    def greet(name), do: "Hello, " <> name
    def greet(name, punctuation), do: greet(name) <> punctuation
    defmacro shout(text), do: quote(do: String.upcase(unquote(text)))
    defp secret, do: :secret
    def uses_secret, do: secret()
  end

  defprotocol SdmapBeamTest.Size do
    def size(value)
  end

  defimpl SdmapBeamTest.Size, for: List do
    def size(list), do: length(list)
  end

  defmodule SdmapBeamTest.Point do
    defstruct [:x, :y]
  end

  defmodule SdmapBeamTest.Failure do
    defexception [:message]
  end

  defmodule SdmapBeamTest.Order do
    @enforce_keys [:id]
    defstruct [:id, lines: [], customer: nil, on_change: &SdmapBeamTest.Hello.greet/1]
  end

  defmodule SdmapBeamTest.Page do
    @external_resource "priv/page.txt"
    @external_resource "/build/app/priv/page.html"
    @external_resource "priv/page.txt"
    def html, do: "<p>"
  end

  defmodule SdmapBeamTest.Shapes do
    def origin, do: %SdmapBeamTest.Point{x: 0, y: 0}
    def size(value), do: SdmapBeamTest.Size.size(value)
    def failures, do: [SdmapBeamTest.Failure]
  end
  """

  @kept ~w(Attr Line Type AtU8 Code StrT ImpT ExpT FunT LitT)c

  # Compiles the modules of `@source` as a release would ship them: only
  # the chunks that `mix release` keeps.
  setup_all do
    modules =
      for {module, binary} <- Code.compile_string(@source, "lib/sdmap_beam_test.ex"), into: %{} do
        {:ok, _, chunks} = :beam_lib.all_chunks(binary)
        {:ok, stripped} = :beam_lib.build_module(for {id, _} = c <- chunks, id in @kept, do: c)
        {module, stripped}
      end

    %{modules: modules}
  end

  defp read!(modules, module) do
    {:ok, info} = Module.read(Map.fetch!(modules, module))
    info
  end

  test "reads the name, language, source file and kind of an Elixir module", %{modules: m} do
    hello = read!(m, SdmapBeamTest.Hello)
    assert hello.name == "SdmapBeamTest.Hello"
    assert hello.language == :elixir
    assert hello.kind == "module"
    assert hello.behaviours == ["SdmapBeamTest.Greeter"]
    assert hello.source_file == "lib/sdmap_beam_test.ex"
  end

  test "reads the files that @external_resource names, sorted and once", %{modules: m} do
    assert read!(m, SdmapBeamTest.Page).external_resources ==
             ["/build/app/priv/page.html", "priv/page.txt"]

    assert read!(m, SdmapBeamTest.Hello).external_resources == []
  end

  test "lists exported functions and macros, not private or generated ones", %{modules: m} do
    assert read!(m, SdmapBeamTest.Hello).functions == [
             %{name: "greet", arity: 1, kind: :function},
             %{name: "greet", arity: 2, kind: :function},
             %{name: "shout", arity: 1, kind: :macro},
             %{name: "uses_secret", arity: 0, kind: :function}
           ]
  end

  test "tells the kinds of modules apart by their exports", %{modules: m} do
    kinds =
      for module <- Map.keys(m), into: %{} do
        info = read!(m, module)
        {info.name, info.kind}
      end

    assert kinds == %{
             "SdmapBeamTest.Greeter" => "behaviour",
             "SdmapBeamTest.Hello" => "module",
             "SdmapBeamTest.Size" => "protocol",
             "SdmapBeamTest.Size.List" => "implementation",
             "SdmapBeamTest.Point" => "struct",
             "SdmapBeamTest.Failure" => "exception",
             "SdmapBeamTest.Order" => "struct",
             "SdmapBeamTest.Page" => "module",
             "SdmapBeamTest.Shapes" => "module"
           }
  end

  test "reads the fields of a struct in the order of defstruct", %{modules: m} do
    assert read!(m, SdmapBeamTest.Point).fields == ["x", "y"]
    assert read!(m, SdmapBeamTest.Order).fields == ["id", "lines", "customer", "on_change"]
    assert read!(m, SdmapBeamTest.Failure).fields == ["message"]
    assert read!(m, SdmapBeamTest.Hello).fields == []
  end

  test "lists the atoms that the code and the literals of a module name", %{modules: m} do
    shapes = read!(m, SdmapBeamTest.Shapes).named

    for name <- ~w(Elixir.SdmapBeamTest.Point Elixir.SdmapBeamTest.Size
                   Elixir.SdmapBeamTest.Failure),
        do: assert(name in shapes)

    refute "Elixir.SdmapBeamTest.Shapes" in shapes
    assert shapes == Enum.sort(shapes)
    assert "Elixir.SdmapBeamTest.Hello" in read!(m, SdmapBeamTest.Order).named
  end

  test "reads an Erlang module with a behaviour and an upper case name" do
    source = ~c"""
    -module('SdmapBeamTest.Server').
    -behaviour(gen_server).
    -export([init/1, handle_call/3, handle_cast/2]).
    init(State) -> {ok, State}.
    handle_call(_Request, _From, State) -> {reply, ok, State}.
    handle_cast(_Request, State) -> {noreply, State}.
    """

    {:ok, tokens, _} = :erl_scan.string(source)
    forms = for form <- split_forms(tokens), do: elem(:erl_parse.parse_form(form), 1)
    {:ok, _, binary} = :compile.forms(forms, [:binary])

    assert {:ok, info} = Module.read(binary)
    assert info.name == ":SdmapBeamTest.Server"
    assert info.language == :erlang
    assert info.kind == "module"
    assert info.behaviours == ["gen_server"]
    assert info.source_file == nil

    assert Enum.map(info.functions, &{&1.name, &1.arity}) == [
             {"handle_call", 3},
             {"handle_cast", 2},
             {"init", 1}
           ]
  end

  test "reads a module of Erlang/OTP from its file" do
    assert {:ok, info} = :gen_server |> :code.which() |> File.read!() |> Module.read()
    assert info.name == "gen_server"
    assert info.kind == "behaviour"
    assert %{name: "call", arity: 2, kind: :function} in info.functions
  end

  test "reports what is not a BEAM file" do
    assert Module.read("not a BEAM file") == {:error, :not_beam}
    assert Module.read(<<0x1F, 0x8B, 8, 0>>) == {:error, :compressed}
  end

  test "reports a missing atom table or export table", %{modules: m} do
    binary = Map.fetch!(m, SdmapBeamTest.Point)
    {:ok, chunks} = SdmapBeam.Chunks.read(binary)

    without = fn id ->
      body = for {k, v} <- Enum.sort(chunks), k != id, into: <<>>, do: chunk(k, v)
      <<"FOR1", byte_size(body) + 4::32, "BEAM", body::binary>>
    end

    assert Module.read(without.("AtU8")) == {:error, {:missing_chunk, "AtU8"}}
    assert Module.read(without.("ExpT")) == {:error, {:missing_chunk, "ExpT"}}
    assert {:ok, %{behaviours: []}} = Module.read(without.("Attr"))
  end

  defp chunk(id, data) do
    pad = rem(4 - rem(byte_size(data), 4), 4)
    <<id::binary, byte_size(data)::32, data::binary, 0::size(pad)-unit(8)>>
  end

  defp split_forms(tokens) do
    tokens
    |> Enum.chunk_while(
      [],
      fn
        {:dot, _} = dot, acc -> {:cont, Enum.reverse([dot | acc]), []}
        token, acc -> {:cont, [token | acc]}
      end,
      fn acc -> {:cont, acc} end
    )
    |> Enum.reject(&(&1 == []))
  end
end
