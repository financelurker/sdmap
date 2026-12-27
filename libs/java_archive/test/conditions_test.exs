# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ConditionsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{ClassFile, Zip}

  # Built by javac from test/fixtures/control-flow/src (build.sh).
  @jar Path.expand("fixtures/control-flow/control-flow.jar", __DIR__)

  setup_all do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "io/sdmap/flow/Conditions.class"))
    {:ok, bytes} = Zip.read(jar, entry)
    {:ok, class} = ClassFile.parse(bytes, control_flow: true)

    %{
      texts:
        Map.new(class.methods, fn m ->
          {m.name,
           for(%{"kind" => "decision"} = n <- m.control_flow["nodes"], do: n["condition"])}
        end)
    }
  end

  test "compares numbers that may be NaN as the source does", %{texts: t} do
    assert t["less"] == ["d < 2.5"]
    assert t["notLess"] == ["!(d < 2.5)"]
    assert t["atMost"] == ["f <= 0.1"]
    assert t["notAtMost"] == ["!(f <= 0.1)"]
    assert t["sameRate"] == ["rate == 1.0"]
  end

  test "names elements of arrays and variables that change", %{texts: t} do
    assert t["element"] == ["counts[i + 1] > 3"]
    assert t["afterwards"] == ["i++ < 3"]
    # The update is a node of its own before the decision.
    assert t["before"] == ["counts[i] != 0"]
    assert t["countdown"] == ["i-- > 0"]
    assert t["assigned"] == ["(n = read()) != -1"]
  end

  test "names what the code computes", %{texts: t} do
    assert t["shifted"] == ["i << 2 == 8", "l >>> 3 > 1"]
    assert t["negative"] == ["-i > j", "-(i + j) > 1", "-(-i) > 1"]

    assert t["converted"] == [
             "(int) l > i",
             "l > i",
             # Without the cast, Java divides and shifts whole numbers of 32 bits.
             "(double) i / (i + 1) > 0.5",
             "(long) i << 40 > l"
           ]

    assert t["grouped"] == ["((i + 1) * (j + 2)) - 1 > 3"]
  end

  test "sees through casts and variables of the compiler", %{texts: t} do
    assert t["pattern"] == ["next() instanceof Owner"]
    assert t["cast"] == ["isNew()"]
  end

  test "shows characters and truth values as such", %{texts: t} do
    assert t["letter"] == ["c >= 'a'", ~S"charAt(…) == '\n'", "c + 1 == 98", "c == 228"]
    assert t["flags"] == ["x == true", "x != y", "x == (y | x)"]
  end
end
