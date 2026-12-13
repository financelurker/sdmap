# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive.PropertiesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmJavaArchive.Properties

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

  property "keys never raises" do
    check all(bin <- binary()) do
      assert is_list(Properties.keys(bin))
    end
  end
end
