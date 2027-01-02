# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.ChunksTest do
  # Not async: the tests count atoms, which other tests create.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapBeam.{Atoms, Chunks, Compact, Exports, Lines, Literals}

  defp chunk(id, data) do
    pad = rem(4 - rem(byte_size(data), 4), 4)
    <<id::binary, byte_size(data)::32, data::binary, 0::size(pad)-unit(8)>>
  end

  defp beam(chunks) do
    body = for {id, data} <- chunks, into: <<>>, do: chunk(id, data)
    <<"FOR1", byte_size(body) + 4::32, "BEAM", body::binary>>
  end

  defp gen_server, do: :gen_server |> :code.which() |> File.read!()

  test "splits a BEAM file into its chunks" do
    assert {:ok, chunks} = Chunks.read(gen_server())
    assert {:ok, ["gen_server" | _]} = Atoms.read(chunks)

    assert Chunks.read(beam([{"AtU8", "a"}, {"ExpT", "bc"}, {"AtU8", "z"}])) ==
             {:ok, %{"AtU8" => "a", "ExpT" => "bc"}}
  end

  test "reports files that are not BEAM files, compressed, truncated or too large" do
    assert Chunks.read("FOR1") == {:error, :not_beam}
    assert Chunks.read(<<0x1F, 0x8B, 8>>) == {:error, :compressed}
    assert Chunks.read(binary_part(gen_server(), 0, 100)) == {:error, :truncated}
    assert Chunks.read(<<"FOR1", 12::32, "BEAM", "AtU8", 99::32>>) == {:error, :truncated}
    many = for i <- 1..65, do: {"X#{rem(i, 10)}#{div(i, 10)}0", ""}
    assert Chunks.read(beam(many)) == {:error, :too_many_chunks}
    assert Chunks.read(:binary.copy(<<0>>, 64 * 1024 * 1024 + 1)) == {:error, :too_large}
  end

  property "never raises on random or cut input" do
    file = gen_server()

    check all(bytes <- binary(), cut <- integer(0..byte_size(file))) do
      for input <- [
            <<"FOR1", byte_size(bytes) + 4::32, "BEAM", bytes::binary>>,
            binary_part(file, 0, cut)
          ] do
        with {:ok, chunks} <- Chunks.read(input),
             {:ok, atoms} <- Atoms.read(chunks) do
          assert match?({:ok, _}, Exports.read(chunks, atoms)) or
                   match?({:error, _}, Exports.read(chunks, atoms))

          assert match?({:ok, _}, Lines.files(chunks)) or match?({:error, _}, Lines.files(chunks))
        end
      end
    end
  end

  test "reads atom tables with one-byte and compact lengths, never creating atoms" do
    before = :erlang.system_info(:atom_count)
    long = String.duplicate("long_unseen_atom_", 20)
    one_byte = <<2::32, 4, "demo", 4, "fün">>
    compact = <<-2::32-signed, 0x40, "demo", 0x28, 0x54, long::binary>>

    assert Atoms.read(%{"AtU8" => one_byte}) == {:ok, ["demo", "fün"]}
    assert byte_size(long) == 0x154
    assert Atoms.read(%{"AtU8" => compact}) == {:ok, ["demo", long]}
    assert Atoms.read(%{"Atom" => <<1::32, 2, 0xE9, ?t>>}) == {:ok, ["ét"]}
    assert Atoms.read(%{"AtU8" => <<2::32, 4, "demo">>}) == {:error, :malformed}
    assert Atoms.read(%{"AtU8" => <<1::32, 1, 0xFF>>}) == {:error, :malformed}
    assert Atoms.read(%{}) == {:error, {:missing_chunk, "AtU8"}}
    assert :erlang.system_info(:atom_count) == before
  end

  test "reads exports and reports indexes outside the atom table" do
    atoms = ["demo", "run", "MACRO-go"]
    exports = <<3::32, 2::32, 2::32, 10::32, 3::32, 2::32, 12::32, 2::32, 0::32, 14::32>>

    assert Exports.read(%{"ExpT" => exports}, atoms) ==
             {:ok, [{"MACRO-go", 2}, {"run", 0}, {"run", 2}]}

    assert Exports.read(%{"ExpT" => <<1::32, 9::32, 0::32, 0::32>>}, atoms) ==
             {:error, :malformed}

    assert Exports.read(%{"ExpT" => <<2::32, 1::32>>}, atoms) == {:error, :malformed}
    assert Exports.read(%{}, atoms) == {:error, {:missing_chunk, "ExpT"}}
  end

  test "reads the file names of a Line chunk after its items" do
    # Line 5, a switch to the file with index 1, line 6, line 0x10B.
    items = <<0x51, 0x12, 0x61, 0x29, 0x0B>>
    names = <<8::16, "lib/a.ex", 8::16, "lib/b.ex">>
    line = <<0::32, 0::32, 3::32, 3::32, 2::32, items::binary, names::binary>>

    assert Lines.files(%{"Line" => line}) == {:ok, ["lib/a.ex", "lib/b.ex"]}
    assert Lines.files(%{"Line" => line <> "x"}) == {:error, :malformed}
    assert Lines.files(%{"Line" => <<1::32, 0::32, 0::32, 0::32, 0::32>>}) == {:error, :malformed}
    assert Lines.files(%{}) == {:ok, []}
  end

  # Item n stands on line n, in the file `files` has at its place.
  defp line_chunk(files, names) do
    items = for {file, line} <- Enum.with_index(files, 1), do: <<file * 16 + 2, line * 16 + 1>>
    names = for name <- names, do: <<byte_size(name)::16, name::binary>>

    head = <<0::32, 0::32, 0::32, length(items)::32, length(names)::32>>
    %{"Line" => IO.iodata_to_binary([head, items, names])}
  end

  test "tells the lines of a module's source from those of its macros and include files" do
    # Line 2 is the one that uses the macro, for its function.
    chunks = line_chunk([1, 2, 1], ["lib/a.ex", "/elixir/lib/gen_server.ex"])
    assert Lines.source(chunks) == {:ok, "lib/a.ex"}
    assert Lines.items(chunks) == {:ok, [{1, 1}, {0, 2}, {3, 3}]}

    chunks = line_chunk([0, 1], ["include/a.hrl"])
    assert Lines.source(chunks) == {:ok, nil}
    assert Lines.items(chunks) == {:ok, [{1, 1}, {0, 0}]}

    chunks = line_chunk([1, 2], ["/build/src/a.erl", "/build/include/a.hrl"])
    assert Lines.source(chunks) == {:ok, "/build/src/a.erl"}
    assert Lines.items(chunks) == {:ok, [{1, 1}, {0, 0}]}

    # A module whose only lines come from a macro.
    chunks = line_chunk([1, 1], ["/build/deps/protobuf/lib/protobuf.ex"])
    assert Lines.source(chunks) == {:ok, nil}
    assert Lines.items(chunks) == {:ok, [{0, 1}, {0, 2}]}

    assert Lines.items(%{}) == {:ok, []}
    assert Lines.source(%{}) == {:ok, nil}
  end

  test "replaces texts of literals at any depth, and nothing else" do
    term = {:ok, ["/b/lib/a.ex", ~c"/b/lib/a.ex", %{"/b/lib/a.ex" => "see /b/lib/a.ex"}]}
    literals = {:erlang.term_to_binary(term), :erlang.term_to_binary(:"/b/lib/a.ex")}

    assert {replaced, atom} = Literals.replace(literals, %{"/b/lib/a.ex" => "lib/a.ex"})

    assert :erlang.binary_to_term(replaced) ==
             {:ok, ["lib/a.ex", ~c"lib/a.ex", %{"lib/a.ex" => "see /b/lib/a.ex"}]}

    assert atom == elem(literals, 1)
    assert Literals.replace(literals, %{}) == literals
  end

  test "reads values of the compact term encoding" do
    assert Compact.read(<<0x40, "x">>) == {:ok, 0, 4, "x"}
    assert Compact.read(<<0x29, 0x0B>>) == {:ok, 1, 0x10B, ""}
    assert Compact.read(<<0x39, 0x01, 0x00, 0x00>>) == {:ok, 1, 0x10000, ""}
    assert Compact.read(<<0x07>>) == {:error, :malformed}
    assert Compact.read(<<0xF9, 1>>) == {:error, :malformed}
    assert Compact.read_unsigned(<<0x41>>) == {:error, :malformed}
  end
end
