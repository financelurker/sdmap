# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive.SignatureTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmJavaArchive.Signature

  doctest Signature

  test "reads nested classes, arrays, primitives and bounded type parameters" do
    assert Signature.class(
             "<K::Ljava/lang/Comparable<TK;>;V:Ljava/lang/Object;:Ljava/io/Serializable;>" <>
               "Lcom/x/Outer<TK;>.Inner<[[TV;>;Ljava/util/Map<TK;[J>;"
           ) ==
             {:ok,
              %{
                super: "com.x.Outer<K>$Inner<V[][]>",
                interfaces: ["java.util.Map<K, long[]>"]
              }}
  end

  test "rejects what does not follow the grammar" do
    for bad <- ["", "Ljava/lang/Object", "<>Ljava/lang/Object;", "Lcom/x/A<I>;", "TT;", "L;"] do
      assert Signature.class(bad) == :error, bad
    end
  end

  test "limits the nesting of type arguments" do
    deep = String.duplicate("Lx/A<", 40) <> "Lx/B;" <> String.duplicate(">;", 40)
    assert Signature.class(deep) == :error

    shallow = String.duplicate("Lx/A<", 10) <> "Lx/B;" <> String.duplicate(">;", 10)
    assert {:ok, _} = Signature.class(shallow)
  end

  property "never raises" do
    check all(text <- string(Enum.concat([~c"LT<>;:./[*+-IJ", ?a..?c]), max_length: 40)) do
      assert Signature.class(text) == :error or match?({:ok, _}, Signature.class(text))
    end
  end
end
