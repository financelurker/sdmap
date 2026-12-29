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
    # As compiled without the names of variables (`javac -g:none`).
    unnamed = String.replace(bytes, "LocalVariableTable", "NoLocalVariables!!")
    %{texts: texts(bytes), unnamed: texts(unnamed)}
  end

  defp texts(bytes) do
    {:ok, class} = ClassFile.parse(bytes, control_flow: true)

    Map.new(class.methods, fn m ->
      {m.name, for(%{"kind" => "decision"} = n <- m.control_flow["nodes"], do: n["condition"])}
    end)
  end

  test "names the object and the arguments of a call", %{texts: t} do
    assert t["calls"] == [
             "s.startsWith(owner.getName(), other.counts.length)",
             "Objects.equals(s, String.valueOf(true))",
             "s.indexOf(next().hashCode(), 97 + read()) < 0",
             # A string compared with what is named like a secret may be one.
             ~S|password.equals("…")|,
             "Stream.of(owner).anyMatch(Owner::isNew)",
             "Stream.of(owner).anyMatch(…)",
             "new Owner().isNew()",
             "!Objects.equals(s, 1)",
             "next()",
             "Objects.equals(s, false)",
             "x",
             # The code chooses the argument on the way.
             "equals(…)"
           ]
  end

  test "names what a variable without a name holds, if it stays the same", %{unnamed: t} do
    assert t["stored"] == [
             "arg1 == null",
             "next() == null",
             # Not `read() != read()`, as these are two results.
             "… != read()",
             # The field and the parameter may have changed since.
             "… != null",
             "… > 3",
             "String.valueOf(rate) == null",
             # The method stores to the field in between.
             "String.valueOf(…) == null",
             "next().equals(arg1)"
           ]

    assert t["less"] == ["arg1 < 2.5"]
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
    assert t["cast"] == ["o.isNew()"]
  end

  test "shows characters and truth values as such", %{texts: t} do
    assert t["letter"] == ["c >= 'a'", ~S"s.charAt(0) == '\n'", "c + 1 == 98", "c == 228"]
    assert t["flags"] == ["x == true", "x != y", "x == (y | x)"]
  end
end
