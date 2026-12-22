# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.CallbacksTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapBeam.{Atoms, Callbacks, Chunks, Literals, Module}

  @source """
  defmodule SdmapBeamTest.Plugin do
    @callback greet(String.t()) :: String.t()
    @callback hello(term) :: term
    @macrocallback shout(term) :: Macro.t()
    @macrocallback whisper(term) :: Macro.t()
    @optional_callbacks hello: 1, whisper: 1

    def run(module, name), do: module.greet(name)
  end
  """

  @erlang ~c"""
  -module(sdmap_beam_test_server).
  -callback init(term()) -> term().
  -callback handle(term(), term()) -> term().
  -callback stop() -> ok.
  -optional_callbacks([stop/0]).
  """

  setup_all do
    [{_module, binary}] = Code.compile_string(@source, "lib/plugin.ex")
    %{elixir: binary}
  end

  defp erlang_behaviour(options) do
    {:ok, tokens, _} = :erl_scan.string(@erlang)

    forms =
      tokens
      |> Enum.chunk_by(&match?({:dot, _}, &1))
      |> Enum.chunk_every(2)
      |> Enum.map(fn [form, dot] -> elem(:erl_parse.parse_form(form ++ dot), 1) end)

    {:ok, _, binary} = :compile.forms(forms, [:binary | options])
    binary
  end

  defp read(binary) do
    {:ok, chunks} = Chunks.read(binary)
    {:ok, atoms} = Atoms.read(chunks)
    Callbacks.read(chunks, atoms)
  end

  test "reads the callbacks of an Elixir behaviour, optional ones and macros", %{elixir: elixir} do
    assert read(elixir) == [
             %{name: "greet", arity: 1, kind: :function, optional: false},
             %{name: "hello", arity: 1, kind: :function, optional: true},
             %{name: "shout", arity: 1, kind: :macro, optional: false},
             %{name: "whisper", arity: 1, kind: :macro, optional: true}
           ]
  end

  test "reads the callbacks of an Erlang behaviour, with or without compressed literals" do
    expected = [
      %{name: "handle", arity: 2, kind: :function, optional: false},
      %{name: "init", arity: 1, kind: :function, optional: false},
      %{name: "stop", arity: 0, kind: :function, optional: true}
    ]

    assert read(erlang_behaviour([])) == expected
    assert read(erlang_behaviour([:compressed_literals])) == expected
  end

  test "reads the callbacks of a behaviour of Erlang/OTP" do
    callbacks = :gen_server |> :code.which() |> File.read!() |> read()
    assert %{name: "init", arity: 1, kind: :function, optional: false} in callbacks
    assert %{name: "handle_info", arity: 2, kind: :function, optional: true} in callbacks
  end

  test "keeps the callbacks with the module and behaviour_info/1 out of its functions",
       %{elixir: elixir} do
    {:ok, module} = Module.read(elixir)
    assert module.kind == "behaviour"
    assert length(module.callbacks) == 4
    assert Enum.map(module.functions, &{&1.name, &1.arity}) == [{"run", 2}]
  end

  test "gives no callbacks for a module that is no behaviour or has no literals",
       %{elixir: elixir} do
    {:ok, chunks} = Chunks.read(elixir)
    {:ok, atoms} = Atoms.read(chunks)
    assert Callbacks.read(Map.delete(chunks, "LitT"), atoms) == []
    assert Callbacks.read(Map.delete(chunks, "Code"), atoms) == []
    assert Callbacks.read(chunks, Enum.map(atoms, &(&1 <> "x"))) == []
    assert :lists |> :code.which() |> File.read!() |> read() == []
  end

  test "refuses a literal table that states a size over the limit or inflates beyond it" do
    assert Literals.read(%{"LitT" => <<64 * 1024 * 1024 + 1::32, 0>>}) == {:error, :too_large}

    bomb = :zlib.compress(:binary.copy(<<0>>, 16 * 1024 * 1024))
    assert Literals.read(%{"LitT" => <<100::32, bomb::binary>>}) == {:error, :malformed}

    table = <<1::32, 4::32, "abcd">>
    assert Literals.read(%{"LitT" => <<0::32, table::binary>>}) == {:ok, {"abcd"}}
    packed = :zlib.compress(table)
    assert Literals.read(%{"LitT" => <<12::32, packed::binary>>}) == {:ok, {"abcd"}}
    assert Literals.read(%{"LitT" => <<13::32, packed::binary>>}) == {:error, :malformed}
    assert Literals.read(%{"LitT" => <<0::32, 2::32, 4::32, "abcd">>}) == {:error, :malformed}
    assert Literals.read(%{}) == {:ok, {}}
  end

  property "never raises on a damaged literal table or code" do
    {:ok, chunks} = Chunks.read(erlang_behaviour([:compressed_literals]))
    {:ok, atoms} = Atoms.read(chunks)

    check all(
            id <- member_of(["LitT", "Code"]),
            at <- integer(0..(byte_size(chunks[id]) - 1)),
            byte <- integer(0..255),
            cut <- integer(0..byte_size(chunks[id]))
          ) do
      data = chunks[id]
      <<before::binary-size(^at), _, rest::binary>> = data

      for damaged <- [<<before::binary, byte, rest::binary>>, binary_part(data, 0, cut)] do
        assert is_list(Callbacks.read(Map.put(chunks, id, damaged), atoms))
      end
    end
  end
end
