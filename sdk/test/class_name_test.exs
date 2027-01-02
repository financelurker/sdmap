# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ClassNameTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.ClassName

  doctest ClassName

  test "a $ that belongs to a name stays" do
    for name <- ["Order$", "$Proxy12", "$", "$$"] do
      assert ClassName.dotted(name) == name
      assert ClassName.short("com.x." <> name) == name
    end

    assert ClassName.short("Map<com.x.$Proxy1, com.x.Order$>") == "Map<$Proxy1, Order$>"
  end

  test "a class nested in a generic one is joined by a dot" do
    assert ClassName.short("com.x.Outer<com.x.T>$Inner") == "Outer<T>.Inner"
  end

  property "names in ASCII are read as all others" do
    # A letter outside of ASCII makes the same name take the general way.
    parts = member_of(~w(a B Ab1 1 $ _ . .. < > [] , ? com. java.util. \( \) ) ++ [" "])

    check all(text <- map(list_of(parts, max_length: 12), &Enum.join/1)) do
      assert ClassName.short(text <> " é") == ClassName.short(text) <> " é"
    end
  end
end
