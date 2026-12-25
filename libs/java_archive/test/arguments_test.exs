# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ArgumentsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{ClassFile, Zip}

  # Classes built by javac from test/fixtures/control-flow/src (build.sh).
  @jar Path.expand("fixtures/control-flow/control-flow.jar", __DIR__)
  @sink {"java.util.function.Consumer", "accept"}

  defp class(name) do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "io/sdmap/flow/" <> name <> ".class"))
    {:ok, bytes} = Zip.read(jar, entry)
    bytes
  end

  defp arguments(method, opts) do
    {:ok, c} = ClassFile.parse(class("Arguments"), opts)
    m = Enum.find(c.methods, &(&1.name == method))
    for a <- m.arguments, do: {a.occurrence, a.type}
  end

  test "finds the type of the argument of each call by where it comes from" do
    assert arguments("origins", arguments: [@sink]) == [
             {0, {:exact, "io.sdmap.flow.Owner"}},
             {1, {:declared, "io.sdmap.flow.Owner"}},
             {2, {:declared, "io.sdmap.flow.Owner"}},
             {3, {:declared, "io.sdmap.flow.NotFound"}},
             {4, {:declared, "io.sdmap.flow.NotFound"}},
             {5, {:declared, "java.lang.Long"}}
           ]
  end

  test "follows values stored in local variables" do
    assert arguments("variables", arguments: [@sink]) == [
             {0, {:exact, "io.sdmap.flow.Owner"}},
             {1, {:declared, "io.sdmap.flow.Owner"}}
           ]
  end

  test "a method reference is a call that gets what it is handed, on the class of its object" do
    owners = "io.sdmap.flow.Arguments$Owners"
    {:ok, c} = ClassFile.parse(class("Arguments"), arguments: [@sink, {owners, "add"}])
    method = fn name -> Enum.find(c.methods, &(&1.name == name)) end

    assert [%{occurrence: 0, lambda: true, type: {:declared, "io.sdmap.flow.Owner"}}] =
             method.("references").arguments

    # Compilers before Java 23 name java.util.List, which declares `add`.
    assert [%{call: {^owners, "add", _}, lambda: true}] = method.("inherited").arguments
    assert [{{^owners, "add", _}, _}] = method.("inherited").lambdas
  end

  test "names the call" do
    {:ok, c} = ClassFile.parse(class("Arguments"), arguments: [@sink])
    m = Enum.find(c.methods, &(&1.name == "variables"))

    assert Enum.uniq(Enum.map(m.arguments, & &1.call)) == [
             {"java.util.function.Consumer", "accept", "(Ljava/lang/Object;)V"}
           ]
  end

  test "is empty without the option" do
    assert arguments("origins", []) == []
  end

  test "lists the class constants of a method in code order" do
    {:ok, c} = ClassFile.parse(class("Arguments"))
    m = Enum.find(c.methods, &(&1.name == "supports"))
    assert m.classes == ["io.sdmap.flow.Owner", "io.sdmap.flow.NotFound"]

    # The sequence holds them too, between the calls: `int.class` is a
    # static field read (Integer.TYPE), no class constant.
    assert [
             {:class, "io.sdmap.flow.Owner"},
             {:call, {"java.lang.Class", "isAssignableFrom", _}},
             {:class, "io.sdmap.flow.NotFound"},
             {:field, {"java.lang.Integer", "TYPE", _}}
           ] = m.sequence
  end
end
