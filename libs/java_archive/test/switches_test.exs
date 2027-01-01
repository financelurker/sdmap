# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.SwitchesTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{ClassFile, ControlFlow, Switches, Zip}

  # Classes built by javac from test/fixtures/control-flow/src (build.sh).
  @jar Path.expand("fixtures/control-flow/control-flow.jar", __DIR__)

  setup_all do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)

    classes =
      for entry <- entries, String.starts_with?(entry.name, "io/sdmap/flow/Switches") do
        {:ok, bytes} = Zip.read(jar, entry)
        {:ok, class} = ClassFile.parse(bytes, control_flow: true)
        class
      end

    class = classes |> Switches.name() |> Enum.find(&(&1.name == "io.sdmap.flow.Switches"))
    %{flows: Map.new(class.methods, &{&1.name, &1.control_flow})}
  end

  # The conditions of a method, each with the calls or the kind of node its
  # ways lead to.
  defp decisions(%{"nodes" => nodes, "edges" => edges}) do
    for {%{"kind" => "decision"} = node, i} <- Enum.with_index(nodes) do
      ways = for %{"from" => ^i} = e <- edges, into: %{}, do: {e["guard"], name(nodes, e["to"])}
      {node["condition"], ways}
    end
  end

  defp name(nodes, i) do
    case Enum.at(nodes, i) do
      %{"kind" => "call", "method" => key} -> key |> String.split(["#", "("]) |> Enum.at(1)
      %{"kind" => kind} -> kind
    end
  end

  defp calls(%{"nodes" => nodes}),
    do: for({%{"kind" => "call"}, i} <- Enum.with_index(nodes), do: name(nodes, i))

  test "names the texts of a switch, also those with the same hash code", %{flows: f} do
    assert decisions(f["text"]) == [
             {"s", %{~S(case "Aa") => "a", ~S(case "BB", "three") => "b", "default" => "c"}}
           ]

    assert calls(f["text"]) == ["a", "b", "c"]
  end

  test "does not name a value that depends on a branch", %{flows: f} do
    assert [{"p()", _}, {nil, %{~S(case "x") => "a", "default" => "b"}}] =
             decisions(f["textOfChoice"])
  end

  test "has only the cases of the source, not the numbers between them", %{flows: f} do
    assert decisions(f["textWithDefaultWithin"]) == [
             {"s", %{~S(case "x") => "a", ~S(case "y") => "c", "default" => "b"}}
           ]

    assert decisions(f["gap"]) == [
             {"n", %{"case 1" => "a", "case 3" => "b", "default" => "c"}}
           ]

    assert decisions(f["gapOfThisFile"]) == [
             {"color", %{"case RED" => "a", "case GREEN" => "b", "default" => "c"}}
           ]
  end

  test "names the constants of an enum", %{flows: f} do
    assert decisions(f["enumOfJdk"]) == [
             {"unit", %{"case SECONDS, DAYS" => "a", "default" => "b"}}
           ]

    assert calls(f["enumOfJdk"]) == ["a", "b"]
  end

  test "leaves out the default that javac adds for complete cases", %{flows: f} do
    assert [{"color", ways}] = decisions(f["enumOfThisFile"])
    assert ways |> Map.keys() |> Enum.sort() == ["case BLUE", "case GREEN", "case RED"]
    refute Enum.any?(f["enumOfThisFile"]["nodes"], &(&1["kind"] in ["throw", "create"]))
  end

  test "keeps a default that throws in the source", %{flows: f} do
    assert [{"color", %{"case RED" => "a", "default" => "create"}}] = decisions(f["ownError"])
  end

  test "keeps a switch on ordinal() that the source writes", %{flows: f} do
    assert [{"unit.ordinal()", %{"case 0" => "a"}}] = decisions(f["ordinalOfJdk"])
    assert calls(f["ordinalOfJdk"]) == ["ordinal", "a", "b"]
  end

  test "names type patterns", %{flows: f} do
    assert [{"shape", ways}, {"s.side() <= 1", _}] = decisions(f["types"])
    assert %{"case Circle" => "a", "case Pair" => "left"} = ways
    refute is_map_key(ways, "default")
    # The accessors of the record throw nothing but what they throw.
    assert f["types"]["regions"] == []
    refute "requireNonNull" in calls(f["types"])
  end

  test "names null, types and constants where a switch has them", %{flows: f} do
    assert decisions(f["constants"]) == [
             {"o", %{"case null" => "a", "case String" => "b", "default" => "c"}}
           ]

    assert decisions(f["enumOrNull"]) == [
             {"color", %{"case null" => "a", "case GREEN" => "b", "default" => "c"}}
           ]
  end

  test "writes characters as Java does", %{flows: f} do
    assert [{"c", %{"case 'a'" => "a", ~S(case '\'') => "b"}}] = decisions(f["character"])
  end

  test "a condition that only computes a value is no decision", %{flows: f} do
    assert decisions(f["values"]) == [{"p()", %{"true" => "q", "false" => "merge"}}]
  end

  test "a return of a condition has it as its text", %{flows: f} do
    text = fn name -> for %{"kind" => "return"} = n <- f[name]["nodes"], do: n["text"] end
    assert decisions(f["compared"]) == []
    assert text.("compared") == ["m > 3"]
    assert text.("combined") == [nil]
    assert [{"m > 3", _}] = decisions(f["number"])
  end

  test "names conditions that combine values", %{flows: f} do
    assert [{"!(p() & q())", _}, {"(m & 4) != 0", _}] = decisions(f["eager"])
  end

  test "code in another shape stays as it is" do
    hash = {:call, {"java.lang.String", "hashCode", "()I"}, :instance}

    code = [
      {0, {:load, 1}},
      {1, {:store, 2}},
      {2, {:const, "-1", "I"}},
      {3, {:store, 3}},
      {4, {:load, 2}},
      {5, hash},
      {6, {:switch, 8, [{97, 7}]}},
      {7, {:load, 2}},
      {8, :return}
    ]

    assert Switches.read({code, []}, "x.Y", []) == {code, []}
    assert %{"nodes" => nodes} = ControlFlow.build(code, 9, [], [], [])
    assert Enum.map(nodes, & &1["kind"]) == ~w(initial call decision merge return final)
  end

  describe "what decides by a value that a caller may give" do
    setup do
      jar = File.read!(@jar)
      {:ok, entries, _} = Zip.entries(jar)

      classes =
        for entry <- entries, String.starts_with?(entry.name, "io/sdmap/flow/Decides") do
          {:ok, bytes} = Zip.read(jar, entry)
          {:ok, class} = ClassFile.parse(bytes, control_flow: true)
          class
        end

      class = classes |> Switches.name() |> Enum.find(&(&1.name == "io.sdmap.flow.Decides"))

      ways =
        for m <- class.methods, into: %{} do
          ways =
            for e <- m.control_flow["edges"],
                [asked] <- [for(key <- ~w(when given), asked = e[key], do: asked)] do
              {how, constants} = asked |> Map.delete("tests") |> Enum.at(0)
              {e["guard"], how, Enum.map(constants, &constant/1), asked["tests"]}
            end

          {m.name, ways}
        end

      %{ways: ways}
    end

    defp constant(%{"static" => key}), do: key |> String.split("#") |> List.last()
    defp constant(%{"class" => name}), do: name
    defp constant(%{"constant" => text}), do: text

    test "is on both ways out of a comparison", %{ways: ways} do
      for {method, one, other, constant} <- [
            {"truth", "in", "not_in", "1"},
            {"number", "not_in", "in", "3"},
            {"text", "in", "not_in", ~S("x")},
            {"type", "in", "not_in", "java.lang.String"},
            {"mode", "in", "not_in", "FAST"}
          ] do
        tests = %{"parameter" => 0}

        assert ways[method] == [
                 {"true", one, [constant], tests},
                 {"false", other, [constant], tests}
               ]
      end

      assert [{"true", "in", [~S("x")], tests}, {"false", "not_in", _, tests}] = ways["field"]
      # The read of the field.
      assert tests == %{"node" => 1}
    end

    test "is on the cases of a switch, its default is none of them", %{ways: ways} do
      tests = %{"parameter" => 0}

      assert ways["cases"] == [
               {"case 1, 2", "in", ["1", "2"], tests},
               {"case 7", "in", ["7"], tests},
               {"default", "not_in", ["1", "2", "7"], tests}
             ]

      for {method, name, constant} <- [{"texts", ~S("x"), ~S("x")}, {"modes", "SAFE", "SAFE"}] do
        assert ways[method] == [
                 {"case #{name}", "in", [constant], tests},
                 {"default", "not_in", [constant], tests}
               ]
      end
    end

    test "is not there where the value is another one, or has no constant", %{ways: ways} do
      for method <- ~w(always less), do: assert(ways[method] == [])

      for method <- ~w(changed maybeChanged ofAnother),
          {_guard, _how, _constants, tests} <- ways[method] do
        refute match?(%{"parameter" => _}, tests) or match?(%{"of" => %{"this" => _}}, tests)
      end
    end
  end
end
