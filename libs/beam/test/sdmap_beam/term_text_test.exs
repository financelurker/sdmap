# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.TermTextTest do
  # Not async: the tests count atoms, which other tests create.
  use ExUnit.Case, async: false
  use ExUnitProperties

  doctest SdmapBeam.TermText

  alias SdmapBeam.TermText

  # What `:file.consult/1` reads, in the representation of `SdmapBeam.Term`.
  defp consult(text) do
    path = Path.join(System.tmp_dir!(), "sdmap_beam_#{System.unique_integer([:positive])}.app")
    File.write!(path, text)
    {:ok, terms} = :file.consult(path)
    File.rm!(path)
    Enum.map(terms, &plain/1)
  end

  defp plain(term) when is_atom(term), do: {:atom, Atom.to_string(term)}
  defp plain(term) when is_float(term), do: {:float, term}

  defp plain(term) when is_tuple(term),
    do: {:tuple, term |> Tuple.to_list() |> Enum.map(&plain/1)}

  defp plain(term) when is_map(term),
    do: {:map, Enum.map(term, fn {k, v} -> {plain(k), plain(v)} end)}

  defp plain([h | t]) when is_list(t), do: [plain(h) | plain(t)]
  defp plain([h | t]), do: {:improper_list, [plain(h)], plain(t)}
  defp plain(term), do: term

  @app ~S"""
  %% An application resource file.
  {application, sdmap_demo,
   [{description, "Démo of \"quotes\"\n" " and adjacent strings"},
    {vsn, "0.1.0"},
    {modules, ['Elixir.Demo', demo_erl, 'with space']},
    {registered, []},
    {applications, [kernel, stdlib, elixir]},
    {included_applications, []},
    {env, [{limit, 16#ff}, {big, 1_000_000}, {neg, -3}, {ratio, 2.5e-1},
           {char, $a}, {esc, $\n}, {bin, <<"bytes", 0, 255>>},
           {map, #{key => value}}, {tail, [a | b]}, {octal, "\101\x42\x{43}"}]},
    {mod, {'Elixir.Demo.Application', []}}]}.
  """

  test "reads an .app file as :file.consult does" do
    {:ok, [{:tuple, _}] = terms} = TermText.read(@app)
    assert terms == consult(@app)
  end

  test "reads a .rel file with several terms" do
    rel = ~S"""
    {release,{"sdmap","0.1.0"},{erts,"17.1.3"},
     [{kernel,"11.0.5"},{stdlib,"8.1.3"},{sdmap_core,"0.1.0",load}]}.
    {other, term}.
    """

    assert {:ok, [_, _] = terms} = TermText.read(rel)
    assert terms == consult(rel)
  end

  test "reports syntax errors with their line and refuses deep nesting" do
    assert TermText.read("{a, b}") == {:error, {:syntax, 1}}
    assert TermText.read("{a,\n Variable}.") == {:error, {:syntax, 2}}
    assert TermText.read("{a, 1 + 2}.") == {:error, {:syntax, 1}}
    assert TermText.read("fun() -> ok end.") == {:error, {:syntax, 1}}
    assert TermText.read(~S|"open|) == {:error, {:syntax, 1}}

    assert TermText.read(String.duplicate("[", 100) <> String.duplicate("]", 100) <> ".") ==
             {:error, :too_deep}

    assert TermText.read(<<0xFF, ?.>>) == {:error, {:syntax, 1}}
  end

  property "never raises and never creates an atom" do
    check all(
            text <- string(:printable, max_length: 60),
            name <- string(:alphanumeric, min_length: 20, max_length: 30)
          ) do
      fresh = "{x" <> String.downcase(name) <> ", '" <> name <> "'}."
      before = :erlang.system_info(:atom_count)
      assert {:ok, [_]} = TermText.read(fresh)
      assert match?({:ok, _}, TermText.read(text)) or match?({:error, _}, TermText.read(text))
      assert :erlang.system_info(:atom_count) == before
    end
  end
end
