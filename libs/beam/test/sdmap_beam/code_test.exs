# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.CodeTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapBeam.{Atoms, Chunks, Code, Compact}

  @source """
  defmodule SdmapBeamCodeTest.Build do
    def run(config, items) do
      plan = plan(config)
      Enum.map(items, fn item -> SdmapBeamCodeTest.Store.put(plan, item) end)
    end

    defp plan(config), do: :lists.reverse(config)

    def names(items), do: for(i <- items, do: SdmapBeamCodeTest.Store.name(i))

    def via(store, item) do
      store.put(:plan, item)
      apply(store, :name, [item])
    end

    def by_name(store, fun, item), do: apply(store, fun, [item])
  end

  defmodule SdmapBeamCodeTest.Store do
    def put(plan, item), do: {plan, item}
    def name(item), do: inspect(item)
  end
  """

  @kept ~w(Attr Line Type AtU8 Code StrT ImpT ExpT FunT LitT)c

  setup_all do
    modules =
      for {module, binary} <- Elixir.Code.compile_string(@source, "lib/build.ex"), into: %{} do
        {:ok, _, chunks} = :beam_lib.all_chunks(binary)
        {:ok, stripped} = :beam_lib.build_module(for {id, _} = c <- chunks, id in @kept, do: c)
        {module, stripped}
      end

    %{modules: modules}
  end

  defp read(binary) do
    {:ok, chunks} = Chunks.read(binary)
    {:ok, atoms} = Atoms.read(chunks)
    Code.read(chunks, atoms)
  end

  defp function(functions, name, arity),
    do: Enum.find(functions, &(&1.name == name and &1.arity == arity)) || flunk("no #{name}")

  test "lists local and remote calls and anonymous functions in the order of the code",
       %{modules: modules} do
    {:ok, functions} = read(modules[SdmapBeamCodeTest.Build])

    run = function(functions, "run", 2)
    assert run.line == 2

    # The anonymous function takes the captured `plan` as an argument too.
    assert [{:local, "plan", 1}, {:fun, "-run/2-fun-0-", 2}, {:remote, "Elixir.Enum", "map", 2}] =
             run.calls

    lambda = function(functions, "-run/2-fun-0-", 2)
    assert {:remote, "Elixir.SdmapBeamCodeTest.Store", "put", 2} in lambda.calls

    assert function(functions, "plan", 1).calls == [{:remote, "lists", "reverse", 1}]
    assert function(functions, "plan", 1).line == 7
  end

  test "lists a call on a module known only at run time by the name of its function",
       %{modules: modules} do
    {:ok, functions} = read(modules[SdmapBeamCodeTest.Build])

    # `apply/3` with a literal list is the same call; the second is a
    # tail call.
    assert function(functions, "via", 2).calls == [{:dynamic, "put", 2}, {:dynamic, "name", 1}]

    # The name of the function is known only at run time too.
    assert function(functions, "by_name", 3).calls == []
  end

  test "agrees with OTP's disassembler", %{modules: modules} do
    for {_module, binary} <- modules do
      {:ok, functions} = read(binary)
      {:beam_file, _, _, _, _, code} = :beam_disasm.file(binary)

      assert Enum.map(functions, &{&1.name, &1.arity}) ==
               for({:function, f, a, _, _} <- code, do: {to_string(f), a})
    end
  end

  test "reports a module without code or with an unknown opcode", %{modules: modules} do
    {:ok, chunks} = Chunks.read(modules[SdmapBeamCodeTest.Store])
    {:ok, atoms} = Atoms.read(chunks)
    assert Code.read(Map.delete(chunks, "Code"), atoms) == {:error, {:missing_chunk, "Code"}}

    <<size::32, 0::32, _max::32, rest::binary>> = chunks["Code"]
    later = %{chunks | "Code" => <<size::32, 0::32, 250::32, rest::binary>>}
    assert Code.read(later, atoms) == {:error, {:unknown_opcode, 250}}
  end

  test "reports a function with more arguments than BEAM allows", %{modules: modules} do
    {:ok, chunks} = Chunks.read(modules[SdmapBeamCodeTest.Store])
    {:ok, atoms} = Atoms.read(chunks)
    <<_size::32, 0::32, max::32, _::binary>> = chunks["Code"]

    # label 1, func_info with the module, atom 2 and the arity, label 2,
    # return, int_code_end.
    code = fn arity ->
      stream = <<1, 0x10, 2, 0x12, 0x22>> <> arity <> <<1, 0x20, 19, 3>>
      %{chunks | "Code" => <<16::32, 0::32, max::32, 3::32, 0::32>> <> stream}
    end

    assert {:ok, [%{arity: 255}]} = Code.read(code.(<<0x08, 0xFF>>), atoms, control_flow: :elixir)

    # 256 and 2^40: a damaged file must not make the control flow allocate
    # a register for each argument.
    for arity <- [<<0x28, 0x00>>, <<0x98, 1, 0, 0, 0, 0, 0>>] do
      assert Code.read(code.(arity), atoms, control_flow: :elixir) == {:error, :malformed}
    end
  end

  property "never raises on a damaged Code chunk", %{modules: modules} do
    {:ok, chunks} = Chunks.read(modules[SdmapBeamCodeTest.Build])
    {:ok, atoms} = Atoms.read(chunks)
    code = chunks["Code"]

    check all(at <- integer(0..(byte_size(code) - 1)), byte <- integer(0..255), cut <- boolean()) do
      <<before::binary-size(^at), _, rest::binary>> = code
      damaged = if cut, do: before, else: before <> <<byte>> <> rest

      assert match?({:ok, _}, Code.read(%{chunks | "Code" => damaged}, atoms)) or
               match?({:error, _}, Code.read(%{chunks | "Code" => damaged}, atoms))
    end
  end

  describe "operands" do
    test "read the extended forms" do
      # A list of two values, a literal, a typed register, an allocation list.
      assert Compact.operand(<<0x17, 0x20, 0x13, 0x23>>) == {:ok, {:list, [{3, 1}, {3, 2}]}, ""}
      assert Compact.operand(<<0x47, 0x50>>) == {:ok, {:literal, 5}, ""}
      assert Compact.operand(<<0x57, 0x13, 0x20>>) == {:ok, {:typed, {3, 1}, 2}, ""}
      assert Compact.operand(<<0x37, 0x10, 0x00, 0x30>>) == {:ok, {:alloc, [{0, 3}]}, ""}
    end

    test "read an integer of two or more bytes as two's complement" do
      assert Compact.operand(<<25, 255, 255>>) == {:ok, {1, -1}, ""}
      assert Compact.operand(<<57, 0, 156, 64>>) == {:ok, {1, 40_000}, ""}
      assert Compact.operand(<<57, 255, 99, 192>>) == {:ok, {1, -40_000}, ""}
      assert Compact.operand(<<105, 232>>) == {:ok, {1, 1000}, ""}
    end

    test "skip an integer of more than eight bytes" do
      big = <<0xF9, 0x00>> <> :binary.copy(<<1>>, 9) <> "rest"
      assert Compact.operand(big) == {:ok, {1, :big}, "rest"}
    end

    test "reject a list inside a list and unknown extended forms" do
      assert Compact.operand(<<0x17, 0x10, 0x17, 0x00>>) == {:error, :malformed}
      assert Compact.operand(<<0x67, 0x00>>) == {:error, :malformed}
    end
  end
end
