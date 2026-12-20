# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.IdTest do
  use ExUnit.Case, async: true

  alias SdmapSpec.Id

  doctest Id

  test "element ids are stable, documented digests" do
    # The digest of the canonical JSON ["class","app","com.example.Foo"].
    assert Id.element_id("class", "app", "com.example.Foo") ==
             Id.digest(~s(["class","app","com.example.Foo"]))

    assert Id.digest("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  end

  test "the parts of an element id cannot run into each other" do
    refute Id.element_id("a", "bc", "d") == Id.element_id("ab", "c", "d")
  end

  test "value ids do not depend on map order" do
    assert Id.value_id(%{"a" => 1, "b" => 2}) == Id.value_id(%{"b" => 2, "a" => 1})
  end
end
