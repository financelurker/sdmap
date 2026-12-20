# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.CopiesTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{ClassFile, Copies, Zip}

  # Classes built by javac from test/fixtures/copies/src (build.sh).
  @jar Path.expand("fixtures/copies/copies.jar", __DIR__)
  @customer "io.sdmap.copies.Customer"
  @dto "io.sdmap.copies.CustomerDto"
  @view "io.sdmap.copies.CustomerView"

  defp class(name, opts \\ [copies: true]) do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "io/sdmap/copies/" <> name <> ".class"))
    {:ok, bytes} = Zip.read(jar, entry)
    {:ok, class} = ClassFile.parse(bytes, opts)
    class
  end

  defp method(class, name), do: Enum.find(class.methods, &(&1.name == name))
  defp copies(name), do: method(class("Mapper"), name).copies

  defp getter(name, type), do: {:call, {@customer, name, "()" <> type}}
  defp setter(name, type), do: {:call, {@dto, name, "(" <> type <> ")V"}}

  test "finds getter to setter, field to field and conversions, in bytecode order" do
    assert copies("toDto") == [
             %{
               from: getter("getId", "Ljava/lang/Long;"),
               to: setter("setId", "Ljava/lang/Long;"),
               via: nil
             },
             %{
               from: getter("getName", "Ljava/lang/String;"),
               to: setter("setFullName", "Ljava/lang/String;"),
               via: nil
             },
             %{
               from: getter("getCreated", "Ljava/time/LocalDate;"),
               to: setter("setCreated", "Ljava/lang/String;"),
               via: {"java.lang.String", "valueOf", "(Ljava/lang/Object;)Ljava/lang/String;"}
             },
             %{
               from: {:field, {@customer, "total", "Ljava/math/BigDecimal;"}},
               to: {:field, {@dto, "total", "Ljava/math/BigDecimal;"}},
               via: nil
             },
             %{from: getter("getVisits", "I"), to: setter("setVisits", "J"), via: nil}
           ]
  end

  test "follows local variables and code after a condition" do
    copy = %{
      from: getter("getName", "Ljava/lang/String;"),
      to: setter("setFullName", "Ljava/lang/String;"),
      via: nil
    }

    assert copies("viaVariable") == [copy]
    assert copies("conditional") == [copy]
  end

  test "finds constructor arguments, and the fields a constructor stores its parameters in" do
    init = {@view, "<init>", "(Ljava/lang/Long;Ljava/lang/String;)V"}

    assert copies("toView") == [
             %{from: getter("getId", "Ljava/lang/Long;"), to: {:argument, init, 0}, via: nil},
             %{from: getter("getName", "Ljava/lang/String;"), to: {:argument, init, 1}, via: nil}
           ]

    assert method(class("CustomerView"), "<init>").parameter_fields == [{0, "id"}, {1, "name"}]
  end

  test "reports nothing where the value is computed or not read from an object" do
    assert copies("notCopies") == []
  end

  test "is off without the option" do
    m = method(class("Mapper", []), "toDto")
    assert m.copies == [] and m.parameter_fields == []
  end

  test "forgets the stack at instructions it does not model" do
    getter = {"A", "getX", "()I"}
    setter = {"B", "setX", "(I)V"}

    read_then_write = [
      {:load, 2},
      {:load, 1},
      {:invoke, getter, :virtual},
      {:invoke, setter, :virtual}
    ]

    assert {[%{from: {:call, ^getter}}], []} =
             Copies.scan(read_then_write, "M", "(LA;LB;)V", false)

    interrupted = List.insert_at(read_then_write, 3, :other)
    assert Copies.scan(interrupted, "M", "(LA;LB;)V", false) == {[], []}
  end
end
