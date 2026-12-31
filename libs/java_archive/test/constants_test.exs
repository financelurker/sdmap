# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ConstantsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{ClassFile, Constants, Zip}
  alias SdmapSdk.Element

  # Classes built by javac from test/fixtures/control-flow/src (build.sh).
  @jar Path.expand("fixtures/control-flow/control-flow.jar", __DIR__)

  # The elements of a class as the `jar` analyzer makes them.
  defp elements(name, source) do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "io/sdmap/flow/" <> name <> ".class"))
    {:ok, bytes} = Zip.read(jar, entry)
    {:ok, class} = ClassFile.parse(bytes, control_flow: true)
    fields = for f <- class.fields, do: %{"name" => f.name, "access" => f.access}

    [
      Element.new("unit", source, class.name, attributes: %{"fields" => fields})
      | for m <- class.methods do
          key = "#{class.name}##{m.name}#{m.descriptor}"
          Element.new("function", source, key, attributes: %{"control_flow" => m.control_flow})
        end
    ]
  end

  defp asked(elements, method) do
    e = Enum.find(elements, &(&1.key =~ "Asks##{method}("))
    for %{"when" => holds} <- e.attributes["control_flow"]["edges"], do: holds
  end

  test "a constant of an enum in another archive is one, a field that changes is not" do
    asks = elements("Asks", "app")
    both = Constants.only_final(asks ++ elements("Asks$State", "model"))

    assert [%{"not_in" => _}, %{"in" => [%{"static" => "io.sdmap.flow.Asks$State#OPEN"}]}] =
             asked(both, "pay")

    # Compared with it, or read before it changed.
    assert [_ | _] = asked(asks, "changing")
    assert Enum.all?(asked(both, "changing"), &(&1["tests"] == %{"parameter" => 0}))

    # Nothing tells whether it is final.
    alone = Constants.only_final(asks)
    assert asked(alone, "pay") == []
    assert asked(alone, "chosen") == asked(asks, "chosen")
  end

  test "a constant that only its own equals knows tells where one goes that a caller gives" do
    unit =
      &Element.new("unit", "app", "x.Modes",
        attributes: %{"fields" => [%{"name" => "FULL", "access" => ["static" | &1]}]}
      )

    told = fn tests, access ->
      asked = %{"tests" => tests, "in" => [%{"static" => "x.Modes#FULL", "equal" => true}]}
      nodes = [%{"kind" => "read", "field" => "mode", "of" => %{"this" => true}}]
      flow = %{"nodes" => nodes, "edges" => [%{"from" => 1, "to" => 2, "when" => asked}]}
      code = Element.new("function", "app", "x.C#m()V", attributes: %{"control_flow" => flow})
      [%{attributes: %{"control_flow" => flow}} | _] = Constants.only_final([code, unit.(access)])
      flow["edges"] |> hd() |> Map.drop(["from", "to"])
    end

    for tests <- [%{"parameter" => 0}, %{"node" => 0}] do
      given = %{"tests" => tests, "in" => [%{"static" => "x.Modes#FULL"}]}
      assert told.(tests, ["final"]) == %{"given" => given}
      assert told.(tests, []) == %{}
      assert told.(tests, ["final", "enum"]) == %{"when" => given}
    end

    assert told.(%{"unknown" => true}, ["final"]) == %{}
  end

  test "every class of the name has to agree, and the constants of the JDK are final" do
    field = &%{"name" => "A", "access" => ["static" | &1]}
    unit = &Element.new("unit", &1, "x.S", attributes: %{"fields" => [field.(&2)]})

    kept? = fn static, units ->
      holds = %{"tests" => %{"node" => 1}, "in" => [%{"static" => static}]}
      flow = %{"nodes" => [], "edges" => [%{"from" => 1, "to" => 2, "when" => holds}]}
      code = Element.new("function", "app", "x.C#m()V", attributes: %{"control_flow" => flow})

      [%{attributes: %{"control_flow" => %{"edges" => [edge]}}} | _] =
        Constants.only_final([code | units])

      is_map_key(edge, "when")
    end

    assert kept?.("x.S#A", [unit.("a", ["final"]), unit.("b", ["final"])])
    refute kept?.("x.S#A", [unit.("a", ["final"]), unit.("b", [])])
    refute kept?.("x.S#A", [])
    assert kept?.("java.time.DayOfWeek#MONDAY", [])
    assert kept?.("java.lang.Thread$State#NEW", [])

    # Some of many values, not one of a list.
    for value <-
          ~w(lang.Boolean#TRUE lang.Integer#TYPE math.BigDecimal#ZERO time.LocalDate#MIN util.Locale#ENGLISH),
        do: refute(kept?.("java." <> value, []))
  end
end
