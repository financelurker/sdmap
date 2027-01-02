# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.VersionsTest do
  use ExUnit.Case, async: true

  alias SdmapBeam.{Atoms, Chunks, Code, Module, Opcodes}

  doctest SdmapBeam.Opcodes

  # The same sources built by each supported version of Erlang/OTP and
  # Elixir (`fixtures/versions/build.sh`). Each golden file holds what is
  # read of one source: once as the newest version builds it, and what
  # differs for the others.
  @fixtures Path.expand("../fixtures/versions", __DIR__)
  @golden Path.expand("../golden/versions.txt", __DIR__)
  @generated ~w(module_info __info__)

  test "reads what each supported compiler writes" do
    files = @fixtures |> Path.join("{otp,elixir}-*/*.beam") |> Path.wildcard() |> Enum.sort(:desc)
    assert length(files) == 37

    actual =
      files
      |> Enum.group_by(&Path.basename/1)
      |> Enum.sort()
      |> Enum.map_join("\n", fn {name, files} -> source(name, files) end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "what is read changed; run SDMAP_UPDATE_GOLDEN=1 mix test to accept it"
  end

  test "knows the instructions of the compiler that runs the tests" do
    for opcode <- 1..191 do
      {name, arity, _class} = Opcodes.info(opcode)
      assert :beam_opcodes.opname(opcode) == {name, arity}
    end
  end

  # No other instruction may be skipped without notice: the source names
  # each one that the analysis reads, and the others are counted.
  test "counts each instruction that it does not read" do
    for opcode <- 1..191, {name, arity, class} = Opcodes.info(opcode) do
      operands = :binary.copy(<<0>>, arity)
      # func_info m:f/0, label 1, the instruction, int_code_end
      stream = <<1, 0x10, 2, 0x12, 0x22, 0x00, 1, 0x20, opcode, operands::binary, 3>>
      code = <<16::32, 0::32, 191::32, 3::32, 1::32, stream::binary>>
      result = Code.read(%{"Code" => code, "ImpT" => <<0::32>>}, ["m", "f"])

      unless class in [:read, :no_effect] do
        assert {:ok, [%{unread: %{^class => 1}}]} = result, "#{name} is not counted"
      end

      if class == :no_effect and opcode != 3 do
        assert {:ok, [%{unread: unread}]} = result
        assert unread == %{}
      end
    end
  end

  defp source(name, [newest | others]) do
    base = read(newest)

    differences =
      for file <- others do
        lines = read(file)
        "== #{version(file)}\n" <> changed("+ ", lines -- base) <> changed("- ", base -- lines)
      end

    "#### #{name}, #{version(newest)}\n" <> changed("", base) <> Enum.join(differences)
  end

  defp version(file), do: file |> Path.dirname() |> Path.basename()
  defp changed(mark, lines), do: Enum.map_join(lines, &(mark <> &1 <> "\n"))

  defp read(file) do
    binary = File.read!(file)
    {:ok, module} = Module.read(binary)
    {:ok, chunks} = Chunks.read(binary)
    {:ok, atoms} = Atoms.read(chunks)
    {:ok, functions} = Code.read(chunks, atoms, control_flow: module.language)

    head =
      for key <- [:kind, :source_file, :behaviours, :fields, :records, :features],
          do: "#{key}: #{inspect(Map.fetch!(module, key))}"

    head ++ for(f <- functions, f.name not in @generated, line <- function(f), do: line)
  end

  defp function(f) do
    mark = if f.generated?, do: " generated"
    unread = for {construct, n} <- Enum.sort(f.unread), do: " #{construct}=#{n}"
    name = "#{f.name}/#{f.arity}"

    ["#{name} line #{f.line}#{mark}#{unread}"] ++
      for %{"kind" => kind} = node <- f.control_flow["nodes"],
          kind not in ["initial", "final", "merge"] do
        "#{name}   #{kind} #{node["condition"] || node["error"] || node["text"] || call(node)}"
      end
  end

  defp call(%{"call" => call}), do: inspect(call)
  defp call(_node), do: "…"
end
