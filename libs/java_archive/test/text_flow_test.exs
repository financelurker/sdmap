# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.TextFlowTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.TextFlow

  @use {"com.x.Client", "use", "(Ljava/lang/String;)V"}
  @concat {:concat, "\u0001\u0001", [],
           "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"}

  defp scan(instructions, descriptor \\ "()V"),
    do: instructions |> Enum.with_index(&{&2, &1}) |> TextFlow.scan(descriptor, true)

  defp used(instructions, descriptor \\ "()V") do
    %{calls: [%{arguments: [value]}]} =
      scan(instructions ++ [{:invoke, @use, :static}], descriptor)

    value
  end

  test "joins the branches of a conditional value" do
    assert used([:push, {:if, 1, :eq, 4}, {:string, "ab"}, {:goto, 5}, {:string, "ac"}]) ==
             [{:one_of, [[{:text, "ab"}], [{:text, "ac"}]]}]

    assert used([:push, {:if, 1, :eq, 4}, {:string, "a"}, {:goto, 5}, :null]) == [{:text, "a"}]
  end

  test "keeps what branches have in common, so that texts do not double" do
    value = [{:load, 0}, :push, {:if, 1, :eq, 5}, {:string, "x"}, @concat]

    assert used(value, "(Ljava/lang/String;)V") ==
             [{:parameter, 0}, {:one_of, [[], [{:text, "x"}]]}]
  end

  test "a map has what either branch puts there" do
    object = "Ljava/lang/Object;"
    put = {:invoke, {"java.util.Map", "put", "(#{object}#{object})#{object}"}, :interface}
    message = "org.springframework.messaging.support.GenericMessage"

    code = [
      {:new, "java.util.HashMap"},
      :dup,
      {:invoke, {"java.util.HashMap", "<init>", "()V"}, :special},
      {:store, 1},
      :push,
      {:if, 1, :eq, 11},
      {:load, 1},
      {:string, "kafka_topic"},
      {:string, "a"},
      put,
      :pop,
      {:new, message},
      :dup,
      {:string, "p"},
      {:load, 1},
      {:invoke, {message, "<init>", "(#{object}Ljava/util/Map;)V"}, :special},
      {:return, :value}
    ]

    assert scan(code).returns == [[{:one_of, [[], [{:text, "a"}]]}]]
  end

  test "a call of a library stays with its object where that is asked for" do
    path = "Lx/Path;"
    get = {"x.Path", "get", "(Ljava/lang/String;)#{path}"}
    step = &[{:string, &1}, {:invoke, get, :interface}]
    code = [{:load, 0}] ++ step.("customer") ++ step.("name") ++ [{:return, :value}]
    gives = fn call, _n -> if call == get, do: :of end

    returns = fn gives ->
      code
      |> Enum.with_index(&{&2, &1})
      |> TextFlow.scan("(#{path})#{path}", true, fn _class -> false end, gives)
      |> Map.fetch!(:returns)
    end

    customer = {:of, [{:parameter, 0}], {:result, get, [[{:text, "customer"}]]}}
    assert returns.(gives) == [[{:of, [customer], {:result, get, [[{:text, "name"}]]}}]]
    assert returns.(fn _call, _n -> nil end) == [[{:result, get, [[{:text, "name"}]]}]]
  end

  test "a text that grows past the bound is unknown" do
    double = [{:load, 0}, {:load, 0}, @concat, {:store, 0}]
    grown = List.flatten(List.duplicate(double, 60)) ++ [{:load, 0}]
    assert used(grown, "(Ljava/lang/String;)V") == [:unknown]
  end

  test "a call is on the class that an instanceof tells, where all that arrives has it" do
    name = {"com.x.Box", "getName", "()Ljava/lang/String;"}
    call = [{:load, 0}, {:invoke, name, :interface}, {:return, :value}]
    test = [{:load, 0}, {:instanceof, "com.x.Host"}]
    returned = &scan(&1, "(Lcom/x/Box;)Ljava/lang/String;").returns
    on_host = [{:result, name, [], "com.x.Host"}]

    assert returned.(test ++ [{:if, 1, :eq, 6} | call] ++ call) ==
             [on_host, [{:result, name, []}]]

    assert returned.(test ++ [{:if, 1, :ne, 6} | call] ++ call) ==
             [[{:result, name, []}], on_host]

    assert returned.(test ++ [{:if, 1, :eq, 4}, {:iinc, 9} | call]) == [[{:result, name, []}]]
  end

  test "a call has the class of its object, whatever its arguments are made of" do
    set = {"com.x.Box", "setName", "(Ljava/lang/String;)V"}
    test = [{:load, 0}, {:instanceof, "com.x.Host"}, {:if, 1, :eq, 9}]

    code =
      test ++ [{:load, 0}, {:string, "a"}, {:string, "b"}, @concat, {:invoke, set, :interface}]

    assert [%{on: "com.x.Host", arguments: [[{:text, "ab"}]]}] =
             scan(code, "(Lcom/x/Box;)V").calls
  end

  test "results, returns and writes" do
    make = {"com.x.Client", "make", "(Ljava/lang/String;)Ljava/lang/String;"}
    field = {"com.x.Client", "url", "Ljava/lang/String;"}

    flow =
      scan([
        {:string, "a"},
        {:invoke, make, :static},
        {:put, field, :static},
        {:string, "b"},
        {:return, :value}
      ])

    assert flow.writes == [{field, [{:result, make, [[{:text, "a"}]]}]}]
    assert flow.returns == [[{:text, "b"}]]
  end

  test "a call of a library gives an object for its text, or the one it is on" do
    create = {"lib.Session", "create", "(Ljava/lang/String;)Llib/Statement;"}
    limit = {"lib.Statement", "limit", "(I)Llib/Statement;"}
    run = {"lib.Statement", "run", "()V"}
    created = [{:load, 0}, {:string, "a"}, {:invoke, create, :interface}]

    gives = fn
      ^create, n -> {:first, "#{n}: "}
      ^limit, _n -> :same
      _call, _n -> nil
    end

    runs = fn code ->
      code
      |> Enum.with_index(&{&2, &1})
      |> TextFlow.scan("(Llib/Session;)V", true, fn _ -> false end, gives)
      |> Map.fetch!(:calls)
      |> Enum.find(&(&1.call == run))
      |> Map.fetch!(:receiver)
    end

    execute = [:push, {:invoke, limit, :interface}, {:invoke, run, :interface}]
    assert runs.(created ++ execute) == [{:text, "0: a"}]
    # The second of the method is another object than the first.
    assert runs.(created ++ [:pop | created] ++ execute) == [{:text, "1: a"}]
  end

  test "a call may give what the lambda gives that it is passed" do
    run = {"lib.Transaction", "run", "(Llib/Callback;)Ljava/lang/String;"}
    sql = {"app.Orders", "lambda$go$0", "()Ljava/lang/String;"}

    code = [
      {:load, 0},
      {:lambda, sql, :static, "()Llib/Callback;"},
      {:invoke, run, :interface},
      {:return, :value}
    ]

    gives = fn call, _n -> if call == run, do: :called end
    code = Enum.with_index(code, &{&2, &1})

    assert %{returns: [[{:called, [{:lambda, ^sql, []}]}]]} =
             TextFlow.scan(code, "(Llib/Transaction;)V", true, fn _ -> false end, gives)
  end

  test "a method reference has the object that it runs on" do
    trim = {"java.lang.String", "strip", "()Ljava/lang/String;"}
    of = {"java.util.List", "of", "(Ljava/lang/Object;)Ljava/util/List;"}
    each = {"java.util.List", "forEach", "(Ljava/util/function/Consumer;)V"}
    consumer = "()Ljava/util/function/Consumer;"

    code = [
      {:string, "a"},
      {:lambda, trim, :virtual, "(Ljava/lang/String;)Ljava/lang/Runnable;"},
      :pop,
      {:string, "b"},
      {:invoke, of, :static},
      {:lambda, trim, :virtual, consumer},
      {:invoke, each, :interface}
    ]

    %{lambdas: lambdas} = code |> Enum.with_index(&{&2, &1}) |> TextFlow.scan("()V", true)

    # The one of an object, and the one that `forEach` hands the elements.
    assert Enum.map(lambdas, &{&1.receiver, &1.arguments, &1.reference}) ==
             [{[{:text, "a"}], [], 0}, {[{:text, "b"}], [], 1}]
  end
end
