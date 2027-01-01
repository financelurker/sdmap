# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.AskedTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  alias SdmapJavaArchive.{Asked, ClassFile, Constants, Switches, Zip}
  alias SdmapSdk.Element
  alias SdmapTest.CallCount

  # Classes built by javac from test/fixtures/control-flow/src (build.sh).
  @jar Path.expand("fixtures/control-flow/control-flow.jar", __DIR__)
  @state "io.sdmap.flow.Answers$State"

  setup_all do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)

    classes =
      for %{name: "io/sdmap/flow/Answers" <> _} = entry <- entries do
        {:ok, bytes} = Zip.read(jar, entry)
        {:ok, class} = ClassFile.parse(bytes, control_flow: true)
        class
      end

    elements =
      for class <- Switches.name(classes) do
        fields = for f <- class.fields, do: %{"name" => f.name, "access" => f.access}
        attributes = %{"kind" => class.kind, "fields" => fields}
        unit = Element.new("unit", "app", class.name, attributes: attributes)

        [
          unit
          | for(m <- class.methods, m.control_flow, do: function(class.name, m))
        ]
      end

    flows =
      for %{type: "function"} = e <- elements |> Enum.concat() |> Constants.only_final(),
          into: %{},
          do: {e.name, e.attributes["control_flow"]}

    %{flows: flows}
  end

  defp function(class, method) do
    Element.new("function", "app", "#{class}##{method.name}#{method.descriptor}",
      name: method.name,
      attributes: %{"control_flow" => method.control_flow}
    )
  end

  # What the method returns, by what holds then.
  defp returned(flows, name) do
    for %{"by_way" => ways} <- flows[name]["nodes"], way <- ways do
      "#{value(way["value"])} if #{Enum.map_join(way["when"], " and ", &asked/1)}"
    end
  end

  defp branches(flows, name),
    do: for(%{"when" => asked} = e <- flows[name]["edges"], do: "#{e["guard"]}: #{asked(asked)}")

  defp asked(%{"tests" => value} = asked) do
    how = if asked["in"], do: "in", else: "not in"
    "#{value(value)} #{how} #{Enum.map_join(asked["in"] || asked["not_in"], "|", &value/1)}"
  end

  defp value(%{"class_of" => of}), do: "class of #{value(of)}"
  defp value(%{"instance_of" => @state}), do: "State"
  defp value(%{"node" => i}), do: "##{i}"
  defp value(%{"parameter" => i}), do: "p#{i}"
  defp value(%{"this" => true}), do: "this"
  defp value(%{"constant" => text}), do: text
  defp value(%{"static" => @state <> "#" <> name}), do: name
  defp value(%{"each" => @state}), do: "each"
  defp value(%{"field" => name, "of" => of}), do: "#{value(of)}.#{name}"

  test "a method that answers says for which constants, however it is written", %{flows: flows} do
    assert returned(flows, "isOpen") == ["0 if #1 not in OPEN", "1 if #1 in OPEN"]
    assert returned(flows, "closed") == ["0 if #1 in 1", "1 if #1 not in 1"]

    assert returned(flows, "over") ==
             ["0 if this not in PAID|GONE", "1 if this in GONE", "1 if this in PAID"]

    assert returned(flows, "overBySwitch") ==
             ["0 if this not in PAID|GONE", "1 if this in PAID|GONE"]

    assert returned(flows, "equal") == [
             "0 if #1 not in OPEN and #4 not in PAID",
             "1 if #1 in OPEN",
             "1 if #1 not in OPEN and #4 in PAID"
           ]

    assert returned(flows, "neither") == [
             "0 if #1 in OPEN",
             "0 if #1 not in OPEN and #3 in PAID",
             "1 if #1 not in OPEN and #3 not in PAID"
           ]

    assert returned(flows, "both") == [
             "0 if #1 in OPEN and #3 not in 1",
             "0 if #1 not in OPEN",
             "1 if #1 in OPEN and #3 in 1"
           ]
  end

  test "a value is compared with what a constant holds", %{flows: flows} do
    assert returned(flows, "paidByCode") == [
             "0 if #1 in null",
             "0 if #1 not in null and #4 not in #5",
             "1 if #1 not in null and #4 in #5"
           ]

    assert returned(flows, "paidByField") == ["0 if #1 not in #3", "1 if #1 in #3"]
    assert returned(flows, "paidByName") == ["0 if #2 not in #1", "1 if #2 in #1"]

    assert returned(flows, "paidByText") == [
             ~s(0 if #1 not in "PAID"),
             ~s(1 if #1 in "PAID")
           ]
  end

  test "a method that finds a constant says for which value", %{flows: flows} do
    assert returned(flows, "byCode") == ["each if p0 in each.code"]
    assert returned(flows, "byGetter") == ["each if #5 in each.getCode()"]
    assert returned(flows, "byText") == ["each if p0 in each.text"]
    assert returned(flows, "named") == ["each if this.text in each.name()"]

    assert returned(flows, "bySwitch") == [
             "GONE if p0 not in 1|2",
             "OPEN if p0 in 1",
             "PAID if p0 in 2"
           ]

    assert returned(flows, "byChoice") == [
             "null if p0 not in 1|2",
             "OPEN if p0 in 1",
             "PAID if p0 in 2"
           ]
  end

  test "nothing is said that the code does not say", %{flows: flows} do
    # The next constant, not the one with the number.
    assert returned(flows, "after") == []
    # Other objects decide themselves what is equal, and a text is no constant.
    assert returned(flows, "tagged") == []
    assert returned(flows, "mixed") == []
    # In a loop, a field may hold something else than before.
    assert returned(flows, "looped") == []
  end

  test "what is not known or too much is not said, but that it was too much", %{flows: flows} do
    assert returned(flows, "never") == ["0 if p0 in OPEN", "0 if p0 not in OPEN"]

    # `true` tells that it is OPEN, but OPEN does not tell that it is `true`.
    assert returned(flows, "partly") == [
             "0 if p0 in OPEN",
             "0 if p0 not in OPEN",
             "1 if p0 in OPEN"
           ]

    # What holds on all ways is left.
    assert returned(flows, "many") == ["0 if ", "1 if p0 in OPEN"]
    cut = for %{"by_way" => ways} <- flows["many"]["nodes"], %{"cut" => true} <- ways, do: true
    assert cut != []
  end

  test "a value may be two things that are not surely different", %{flows: flows} do
    assert "1 if p0 in #1" in returned(flows, "bothCodes")
    assert "1 if p0 in 2" in returned(flows, "numberAndCode")
    assert returned(flows, "twoNumbers") == ["0 if p0 in 1", "0 if p0 not in 1"]
    assert returned(flows, "twoSpellings") == ["0 if p0 not in OPEN", "1 if p0 in OPEN"]
  end

  test "two objects that are not one may still be equal", %{flows: flows} do
    assert returned(flows, "sameText") == ["0 if ", ~s(1 if #1 in "PAID")]
    assert returned(flows, "otherText") == [~s(0 if #1 in "PAID"), "1 if "]
    assert returned(flows, "sameNumber") == ["0 if ", "1 if p0 in CODE"]
    assert returned(flows, "otherState") == ["0 if p0 in OPEN", "1 if p0 not in OPEN"]
    assert returned(flows, "noNumber") == ["0 if p0 not in null", "1 if p0 in null"]
    assert branches(flows, "onlyText") == [~s(true: #1 in "PAID")]
    assert branches(flows, "notText") == [~s(false: #1 in "PAID")]
  end

  test "the type of the object in a parameter is asked for", %{flows: flows} do
    assert returned(flows, "isState") == [
             "0 if class of p0 not in State",
             "1 if class of p0 in State"
           ]

    edges =
      for %{"given" => asked} = e <- flows["onState"]["edges"], do: {e["guard"], asked(asked)}

    assert edges == [
             {"true", "class of p0 in State"},
             {"false", "class of p0 not in State"}
           ]
  end

  test "a field that is read twice is asked for twice", %{flows: flows} do
    # Another value may be there by then: each answer is about its own step.
    assert returned(flows, "changed") == [
             "0 if #1 not in OPEN and #5 not in PAID",
             "1 if #1 not in OPEN and #5 in PAID"
           ]

    assert [%{"kind" => "read"}, %{"kind" => "decision"}, _return, %{"kind" => "call"}, read | _] =
             tl(flows["changed"]["nodes"])

    assert read["kind"] == "read"
  end

  test "the ways out of a switch say for which values", %{flows: flows} do
    assert branches(flows, "number") ==
             [~s(case "A": #1 in "A"), ~s(case "B": #1 in "B"), ~s(default: #1 not in "A"|"B")]

    # Both ways lead to the same step.
    assert branches(flows, "over") == []
  end

  # A value of the run is `{what equals compares, which object it is}`. A constant that is
  # no enum's may be the same object as another one, and one of two equal objects.
  @state_type "Lapp/State;"
  @text_type "Ljava/lang/String;"
  @equals {:call, {"java.util.Objects", "equals", "(Ljava/lang/Object;Ljava/lang/Object;)Z"},
           :static}

  # What the code asks: the branch, the parameter, and what that is compared with.
  @states for name <- ["A", "B"], do: {:static, "app.State", name}
  @numbers [{:constant, "1"}, {:constant, "2"} | for(s <- @states, do: {:field, "code", s})]
  @texts [{:constant, ~s("1")}, {:constant, ~s("2")}, {:static, "app.Text", "T"}]
  @questions for(n <- @numbers, do: {:compare, 0, n}) ++
               for(
                 kind <- [:same, :equals],
                 {i, answers} <- [{1, @texts}, {2, @states}],
                 answer <- answers,
                 do: {kind, i, answer}
               )

  # The value of `{:static, …}` and the like in a run.
  defp now({:parameter, i}, run), do: elem(run.given, i)
  defp now({:equal, constant}, run), do: now(constant, run)
  defp now({:constant, text}, _run), do: {String.trim(text, "\""), text}
  defp now({:field, "code", {:static, _, name}}, run), do: {run.codes[name], :number}
  defp now({:static, _, name}, run), do: run.constants[name]

  defp yes?(:equals, one, other), do: elem(one, 0) == elem(other, 0)
  defp yes?(:compare, one, other), do: elem(one, 0) == elem(other, 0)
  defp yes?(:same, one, other), do: one == other

  # The pc at which the run leaves for the return, by the first block.
  defp run(asked, at, run) do
    case Enum.at(asked, at) do
      nil ->
        at - length(asked)

      {{kind, param, answer}, rel, to} ->
        same? = yes?(kind, now({:parameter, param}, run), now(answer, run))
        jumps? = if rel == :eq, do: same?, else: not same?
        run(asked, if(jumps?, do: at + to, else: at + 1), run)
    end
  end

  defp holds?({{:one_of, some}, :in, others}, run),
    do: Enum.any?(some, &holds?({&1, :in, others}, run))

  defp holds?({value, how, answers}, run) do
    value = now(value, run)
    one? = Enum.any?(answers, &(elem(now(&1, run), 0) == elem(value, 0)))
    # `SdmapJavaArchive.Constants` leaves out what holds only for constants of an enum.
    {:equal, {:static, "app.Text", "T"}} in answers or one? == (how == :in)
  end

  property "each run returns by one of the ways, whatever is the same" do
    check all(
            asked <-
              list_of({member_of(@questions), member_of([:eq, :ne]), integer(1..3)},
                min_length: 1,
                max_length: 14
              ),
            [one, other] <- list_of(member_of(["1", "2"]), length: 2),
            alias? <- boolean(),
            text <- member_of([{"1", ~s("1")}, {"1", :other}, {"2", :other}]),
            number <- member_of(["1", "2", "3"]),
            given <- member_of([{"1", ~s("1")}, {"2", ~s("2")}, {"1", :new}, {"3", :new}, text]),
            state <- member_of(["A", "B", "C"]),
            max_runs: 1_000
          ) do
      size = length(asked)
      b = if alias?, do: {"A", "A"}, else: {"B", "B"}

      run = %{
        given: {{number, :number}, given, {state, state}},
        codes: %{"A" => one, "B" => other},
        constants: %{"A" => {"A", "A"}, "B" => b, "T" => text}
      }

      {blocks, ways, method} = code(asked, size)

      %{1000 => told} = Map.merge(%{1000 => nil}, Asked.returned(blocks, ways, [], method))
      value = {:constant, "#{run(asked, 0, run)}"}

      if told do
        assert Enum.any?(told, fn {returned, questions} ->
                 returned == value and Enum.all?(questions -- [:cut], &holds?(&1, run))
               end)
      end
    end
  end

  # Each question is a block, then three blocks that leave a number for the return.
  defp code(asked, size) do
    asked = Enum.with_index(asked)

    blocks = for {{{kind, _, _}, rel, _}, i} <- asked, do: %{instrs: branch(kind, rel, i)}

    leave =
      for n <- 0..2, do: %{instrs: [{600 + n, {:const, "#{n}", "I"}}, {700 + n, {:goto, 0}}]}

    ways =
      for {{_, _, to}, i} <- asked, do: [{i + 1, "true"}, {min(i + to, size + 2), "false"}]

    uses =
      for {{{kind, param, answer}, _, _}, i} <- asked,
          tests = %{tests: [{:parameter, param}, answer]},
          use <- if(kind == :equals, do: [{i + 500, tests}, {i, result(i)}], else: [{i, tests}]),
          into: %{1000 => %{returns: {:one_of, []}}},
          do: use

    calls = for {{{:equals, _, _}, _, _}, i} <- asked, into: %{}, do: {i + 500, @equals}
    method = %{code: calls, uses: uses, descriptor: "(I#{@text_type}#{@state_type})I"}
    returning = [%{instrs: [{1000, :return}]}]
    {blocks ++ leave ++ returning, ways ++ List.duplicate([{size + 3, nil}], 3) ++ [[]], method}
  end

  defp result(i), do: %{tests: [{:result, i + 500}]}

  # `equals` gives a boolean, and `0` is no.
  defp branch(:equals, :eq, i), do: [{i + 500, @equals}, {i, {:if, :zero, :ne, 0}}]
  defp branch(:equals, :ne, i), do: [{i + 500, @equals}, {i, {:if, :zero, :eq, 0}}]
  defp branch(kind, rel, i), do: [{i, {:if, kind, rel, 0}}]

  # `(a == A || b == B) && (c == C || d == D) && …` with `n` pairs, or one long `||`.
  defp long(n, shape) do
    size = 2 * n
    {yes, no, ending} = {size, size + 1, size + 2}

    blocks =
      for(i <- 0..(size - 1), do: %{instrs: [{i, {:if, :compare, :eq, 0}}]}) ++
        [
          %{instrs: [{yes, {:const, "1", "I"}}, {-1, {:goto, ending}}]},
          %{instrs: [{no, {:const, "0", "I"}}]},
          %{instrs: [{ending, :return}]}
        ]

    # The way past the last question is `yes`, or `no` for a chain.
    ways =
      for i <- 0..(size - 1) do
        case {shape, rem(i, 2)} do
          {:pairs, 0} -> [{i + 1, "true"}, {min(i + 2, yes), "false"}]
          {:pairs, 1} -> [{no, "true"}, {i + 1, "false"}]
          {:chain, _} -> [{if(i + 1 == size, do: no, else: i + 1), "true"}, {yes, "false"}]
        end
      end

    uses =
      for i <- 0..(size - 1),
          into: %{ending => %{returns: {:one_of, []}}},
          do: {i, %{tests: [{:parameter, i}, {:static, "S", "A"}]}}

    method = %{code: %{}, uses: uses, descriptor: "()Z"}
    {blocks, ways ++ [[{ending, nil}], [{ending, nil}], []], method}
  end

  test "the work and the answers grow with the length of a condition" do
    for shape <- [:pairs, :chain] do
      [one, two] =
        for n <- [100, 200] do
          {blocks, ways, method} = long(n, shape)
          run = fn -> Asked.returned(blocks, ways, [], method) end
          {found, calls} = CallCount.by_function(Asked, run)
          # Past the bounds, it says less, and that it does.
          asked = for {_, ways} <- found, {_, asked} <- ways, question <- asked, do: question
          assert length(asked) <= 10 and :cut in asked
          calls |> Map.values() |> Enum.sum()
        end

      assert two < 2.1 * one
    end
  end
end
