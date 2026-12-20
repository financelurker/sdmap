# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.SignatureTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJavaArchive.Signature

  doctest Signature

  test "reads nested classes, arrays, primitives and bounded type parameters" do
    assert Signature.class(
             "<K::Ljava/lang/Comparable<TK;>;V:Ljava/lang/Object;:Ljava/io/Serializable;>" <>
               "Lcom/x/Outer<TK;>.Inner<[[TV;>;Ljava/util/Map<TK;[J>;"
           ) ==
             {:ok,
              %{
                type_parameters: ["K", "V"],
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

  test "reads field types: classes, type variables, arrays and wildcards" do
    assert Signature.field("TT;") == {:ok, "T"}
    assert Signature.field("[Ljava/util/List<*>;") == {:ok, "java.util.List<?>[]"}

    assert Signature.field("Ljava/util/Map<Ljava/lang/String;+Lcom/x/Pet;>;") ==
             {:ok, "java.util.Map<java.lang.String, ? extends com.x.Pet>"}

    # A field type is a reference type: primitives have no signature.
    for bad <- ["", "I", "Ljava/util/List<Lcom/x/Pet;>;X", "Ljava/util/List<"] do
      assert Signature.field(bad) == :error, bad
    end
  end

  test "reads method parameters and results, and skips throws" do
    assert Signature.method("()V") == {:ok, %{parameters: [], returns: "void"}}

    assert Signature.method("([TT;J)Ljava/util/Map<TK;Ljava/util/List<TV;>;>;^TE;") ==
             {:ok, %{parameters: ["T[]", "long"], returns: "java.util.Map<K, java.util.List<V>>"}}

    for bad <- ["", "V", "(V)V", "()", "()Lx/A<;", "()V^I", "()VV"] do
      assert Signature.method(bad) == :error, bad
    end
  end

  property "never raises" do
    check all(text <- string(Enum.concat([~c"LT<>;:./[*+-IJV()^", ?a..?c]), max_length: 40)) do
      for read <- [&Signature.class/1, &Signature.field/1, &Signature.method/1] do
        result = read.(text)
        assert result == :error or match?({:ok, _}, result)
      end
    end
  end
end
