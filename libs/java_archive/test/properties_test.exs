# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.PropertiesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJavaArchive.Properties

  doctest Properties

  test "keys follows the rules of java.util.Properties and drops values" do
    content = """
    # comment=1
    ! other comment
      spaced.key = value
    colon:value
    blank value
    escaped\\ key\\:x=1
    multi.line = first \\
        second
    \\u0041bc=1
    spaced.key=again
    trailing\\
    """

    assert Properties.keys(content) ==
             ["Abc", "blank", "colon", "escaped key:x", "multi.line", "spaced.key", "trailing"]
  end

  test "keys reads ISO-8859-1 when the content is not UTF-8" do
    assert Properties.keys(<<"gr", 0xFC, "n=1">>) == ["grün"]
  end

  test "keys drops a malformed \\u escape without splitting characters" do
    # Not UTF-8, so read as ISO-8859-1: `\\u`, NUL, `¤` and U+0093.
    assert Properties.keys(<<92, 117, 0, 164, 147>>) == [<<0, "¤", 0xC2, 0x93>>]
    assert Properties.keys("\\uZZZZab=1") == ["ZZZZab"]
    assert Properties.keys("\\u00e4\\u00E4=1") == ["ää"]
  end

  test "entries reads values as java.util.Properties does, in file order" do
    content = """
    # comment
    a = one \\
        two
    b\\:c=\\u0041\\tB
    url : jdbc:postgresql://db/x
    empty
    a=again
    """

    assert Properties.entries(content) == [
             {"a", "one two"},
             {"b:c", "A\tB"},
             {"url", "jdbc:postgresql://db/x"},
             {"empty", ""},
             {"a", "again"}
           ]
  end

  property "keys and entries never raise" do
    check all(bin <- binary()) do
      assert is_list(Properties.keys(bin))
      assert is_list(Properties.entries(bin))
    end
  end
end
