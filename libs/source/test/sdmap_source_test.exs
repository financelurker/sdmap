# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSourceTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest SdmapSource

  defp code(name, arity, line, more \\ []) do
    Map.merge(
      %{
        kind: :function,
        name: name,
        arity: arity,
        line: line,
        names: List.duplicate(nil, arity),
        parameters: nil,
        returns: nil,
        documentation: nil,
        deprecated: nil,
        exported: true,
        conditional: false
      },
      Map.new(more)
    )
  end

  defp compiled(name, arity, line, kind \\ :function),
    do: %{kind: kind, name: name, arity: arity, line: line}

  defp changes(source, artifact, written \\ []) do
    {_found, deviations} = SdmapSource.compare(source, artifact, &(&1 in written))
    Enum.map(deviations, &{&1.change, &1.name, &1.arity})
  end

  test "nothing differs where both have the same functions at the same lines" do
    source = [code("add", 2, 3), code("add", 1, 5), code("add", 1, 7, kind: :macro)]
    artifact = [compiled("add", 2, 3), compiled("add", 1, 5), compiled("add", 1, 7, :macro)]
    {found, []} = SdmapSource.compare(source, artifact, fn _ -> false end)
    assert found[{:macro, "add", 1}].line == 7
    assert map_size(found) == 3
  end

  test "a function without a line in the artifact has not moved" do
    assert changes([code("handle", 1, 3, kind: :callback)], [
             compiled("handle", 1, nil, :callback)
           ]) == []
  end

  test "the artifact may lack what nobody else can call or a condition leaves out" do
    source = [
      code("private", 0, 1, exported: false),
      code("debug", 0, 2, conditional: true),
      code("public", 0, 3)
    ]

    assert changes(source, []) == [{:not_in_artifact, "public", 0}]
  end

  test "the source may lack what a macro has written" do
    artifact = [compiled("child_spec", 1, 4), compiled("lost", 0, 9), compiled("info", 0, nil)]
    assert changes([], artifact, [4]) == [{:not_in_source, "lost", 0}]
  end

  test "of the definitions under a condition the one that was compiled counts" do
    source = [
      code("now", 0, 3, names: ["old"], conditional: true),
      code("now", 0, 7, names: ["new"], conditional: true)
    ]

    {found, []} = SdmapSource.compare(source, [compiled("now", 0, 7)], fn _ -> false end)
    assert found[{:function, "now", 0}].names == ["new"]

    {found, [moved]} = SdmapSource.compare(source, [compiled("now", 0, 8)], fn _ -> false end)
    assert found[{:function, "now", 0}].names == ["old"]
    assert %{change: :moved, source_line: 3, artifact_line: 8} = moved
  end

  property "the order of the functions does not matter" do
    # Few names, so that the two lists share many; of equal ones the first counts.
    functions =
      {member_of(~w(a b c)), integer(0..2), integer(1..9)}
      |> tuple()
      |> list_of(max_length: 6)
      |> map(&Enum.uniq_by(&1, fn {name, arity, _line} -> {name, arity} end))

    check all(
            source <- functions,
            artifact <- functions,
            mixed_source <- shuffle(source),
            mixed_artifact <- shuffle(artifact)
          ) do
      result = fn source, artifact ->
        SdmapSource.compare(
          for({n, a, l} <- source, do: code(n, a, l)),
          for({n, a, l} <- artifact, do: compiled(n, a, l)),
          &(&1 == 5)
        )
      end

      assert result.(source, artifact) == result.(mixed_source, mixed_artifact)
    end
  end
end
