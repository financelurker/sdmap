# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.TermTest do
  # Not async: the tests count atoms, which other tests create.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapBeam.Term

  doctest SdmapBeam.Term

  # The representation of `SdmapBeam.Term` of an Erlang term.
  defp plain(term) when is_atom(term), do: {:atom, Atom.to_string(term)}
  defp plain(term) when is_float(term), do: {:float, term}

  defp plain(term) when is_tuple(term),
    do: {:tuple, term |> Tuple.to_list() |> Enum.map(&plain/1)}

  defp plain(term) when is_list(term), do: Enum.map(term, &plain/1)

  defp plain(term) when is_map(term),
    do: {:map, term |> Enum.sort() |> Enum.map(fn {k, v} -> {plain(k), plain(v)} end)}

  defp plain(term), do: term

  defp sorted({:map, pairs}),
    do: {:map, pairs |> Enum.map(fn {k, v} -> {sorted(k), sorted(v)} end) |> Enum.sort()}

  defp sorted({:tuple, elements}), do: {:tuple, Enum.map(elements, &sorted/1)}
  defp sorted(list) when is_list(list), do: Enum.map(list, &sorted/1)
  defp sorted(term), do: term

  defp erlang_term do
    leaf =
      one_of([
        integer(),
        integer(-(2 ** 200)..(2 ** 200)),
        float(),
        member_of([:ok, :error, :"Elixir.Enum", :ünïcödé, true, nil]),
        binary(),
        bitstring(),
        string(:printable)
      ])

    tree(leaf, fn child ->
      one_of([
        list_of(child, max_length: 4),
        map(list_of(child, max_length: 4), &List.to_tuple/1),
        map_of(child, child, max_length: 3)
      ])
    end)
  end

  property "decodes what term_to_binary encodes" do
    check all(term <- erlang_term()) do
      assert {:ok, decoded} = Term.decode(:erlang.term_to_binary(term))
      assert sorted(decoded) == sorted(plain(term))
    end
  end

  test "decodes an improper list and atoms of every encoding" do
    assert Term.decode(:erlang.term_to_binary([1, 2 | :tail])) ==
             {:ok, {:improper_list, [1, 2], {:atom, "tail"}}}

    assert Term.decode(<<131, 100, 3::16, "abc">>) == {:ok, {:atom, "abc"}}
    assert Term.decode(<<131, 115, 2, 0xE9, ?t>>) == {:ok, {:atom, "ét"}}
    assert Term.decode(<<131, 118, 2::16, "ok">>) == {:ok, {:atom, "ok"}}
  end

  property "never raises and never creates an atom" do
    check all(bytes <- binary(), name <- string(:alphanumeric, min_length: 20, max_length: 40)) do
      before = :erlang.system_info(:atom_count)
      fresh = <<131, 119, byte_size(name), name::binary>>
      assert {:ok, {:atom, ^name}} = Term.decode(fresh)

      assert match?({:ok, _}, Term.decode(<<131, bytes::binary>>)) or
               match?({:error, _}, Term.decode(<<131, bytes::binary>>))

      assert :erlang.system_info(:atom_count) == before
    end
  end

  property "reports every truncated encoding" do
    check all(
            term <- erlang_term(),
            binary = :erlang.term_to_binary(term),
            cut <- integer(1..(byte_size(binary) - 1))
          ) do
      assert {:error, _} = Term.decode(binary_part(binary, 0, cut))
    end
  end

  test "refuses deep nesting, long lists claimed by short input and unsupported terms" do
    deep = Enum.reduce(1..100, [], fn _, acc -> [acc] end)
    assert Term.decode(:erlang.term_to_binary(deep)) == {:error, :too_deep}
    assert Term.decode(<<131, 108, 0xFFFFFFFF::32, 106>>) == {:error, :malformed}
    assert Term.decode(:erlang.term_to_binary(self())) == {:error, :unsupported}

    assert Term.decode(:erlang.term_to_binary(String.duplicate("a", 1000), compressed: 9)) ==
             {:error, :unsupported}

    assert Term.decode(<<131, 97, 1, 0>>) == {:error, :malformed}
    assert Term.decode(<<130, 97, 1>>) == {:error, :malformed}
  end

  test "decodes external functions, without creating atoms" do
    count = :erlang.system_info(:atom_count)

    assert Term.decode(:erlang.term_to_binary(%{progress: &Enum.map/2})) ==
             {:ok, {:map, [{{:atom, "progress"}, {:export, "Elixir.Enum", "map", 2}}]}}

    assert Term.decode(<<131, 113, 119, 1, "m", 119, 1, "f", 98, 300::32>>) ==
             {:error, :malformed}

    assert Term.decode(<<131, 113, 97, 1, 119, 1, "f", 97, 0>>) == {:error, :malformed}
    assert Term.decode(:erlang.term_to_binary(fn -> :ok end)) == {:error, :unsupported}
    assert :erlang.system_info(:atom_count) == count
  end

  test "text of strings" do
    assert Term.text(~c"héllo") == {:ok, "héllo"}
    assert Term.text("héllo") == {:ok, "héllo"}
    assert Term.text(<<0xFF>>) == :error
    assert Term.text([{:atom, "x"}]) == :error
    assert Term.text({:atom, "x"}) == :error
  end
end
