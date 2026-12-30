# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaArchive.PathsTest do
  # Counts calls in all processes.
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.{ClassFile, Paths, Zip}

  # Classes built by javac from test/fixtures/paths (build.sh).
  @jar Path.expand("fixtures/paths/paths.jar", __DIR__)
  @pkg "io.sdmap.paths."
  @has_errors {@pkg <> "Errors", "hasErrors", "()Z"}
  @reject {@pkg <> "Errors", "rejectValue", "(Ljava/lang/String;Ljava/lang/String;)V"}
  @add_attribute {@pkg <> "Model", "addAttribute",
                  "(Ljava/lang/String;Ljava/lang/Object;)Lio/sdmap/paths/Model;"}
  @targets [
    {@pkg <> "Model", "addAttribute"},
    {@pkg <> "Errors", "rejectValue"},
    {@pkg <> "Page", "add"},
    {@pkg <> "Page", "setName"}
  ]

  defp class(opts \\ [paths: @targets]) do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "io/sdmap/paths/Views.class"))
    {:ok, bytes} = Zip.read(jar, entry)
    {:ok, class} = ClassFile.parse(bytes, opts)
    class
  end

  defp paths(name), do: Enum.find(class().methods, &(&1.name == name)).paths

  # Each return as {text, conditions}.
  defp returns(name) do
    for r <- paths(name).returns,
        do: {r.value[:text], for({:condition, call, taken} <- r.steps, do: {call, taken})}
  end

  test "without the option, methods have no paths" do
    assert Enum.all?(class([]).methods, &(&1.paths == nil))
  end

  test "a constant return" do
    assert paths("constant") == %{
             calls: [],
             returns: [
               %{
                 value: %{type: "java.lang.String", text: [text: "owners/list"]},
                 line: 13,
                 steps: [],
                 caught: nil
               }
             ],
             truncated: false
           }
  end

  test "a branch on a boolean call is a condition of each path" do
    assert returns("checked") == [
             {[text: "owners/form"], [{@has_errors, true}]},
             {[{:text, "redirect:/owners/"}, :unknown], [{@has_errors, false}]}
           ]

    assert returns("negated") == [
             {[text: "redirect:/done"], [{@has_errors, false}]},
             {[text: "owners/form"], [{@has_errors, true}]}
           ]
  end

  test "a condition stored in a variable and a conditional expression" do
    assert returns("stored") == [
             {[text: "owners/done"], [{@has_errors, false}]},
             {[text: "owners/form"], [{@has_errors, true}]}
           ]
  end

  test "calls of the methods asked for, on the path and in the method" do
    p = paths("checked")

    assert p.calls == [
             %{
               call: @add_attribute,
               receiver: %{type: @pkg <> "Model", parameter: 2},
               arguments: [
                 %{type: "java.lang.String", text: [text: "owner"]},
                 %{type: @pkg <> "Owner", parameter: 0}
               ],
               line: 20
             }
           ]

    assert [
             %{steps: [{:condition, @has_errors, true}]},
             %{steps: [{:condition, @has_errors, false}, {:call, @add_attribute}]}
           ] = p.returns

    assert [%{steps: [{:call, @reject}], line: 40}, %{steps: [], line: 42}] =
             paths("rejected").returns
  end

  test "a helper of the same class is followed" do
    p = paths("helper")

    assert Enum.map(p.returns, & &1.value.text) == [[text: "owners/find"], [text: "owners/list"]]

    assert [
             %{
               arguments: [%{text: [text: "listOwners"]}, %{type: "java.util.List", parameter: 0}]
             },
             %{arguments: [%{text: [text: "total"]}, %{type: "java.lang.Integer"}], line: 49}
           ] = p.calls
  end

  test "an exception handler is a path of its own" do
    assert [
             %{value: %{text: [text: "redirect:/owners"]}, caught: nil},
             %{value: %{text: [text: "owners/form"]}, caught: "java.lang.IllegalStateException"}
           ] = paths("caught").returns
  end

  test "objects with their constructor arguments and calls" do
    assert [%{value: %{object: object}}] = paths("page").returns

    assert object == %{
             class: @pkg <> "Page",
             arguments: [%{type: "java.lang.String", text: [text: "owners/details"]}],
             calls: [
               %{
                 name: "add",
                 arguments: [
                   %{type: "java.lang.String", text: [text: "owner"]},
                   %{type: @pkg <> "Owner", parameter: 0}
                 ]
               }
             ]
           }

    names =
      for r <- paths("named").returns, [%{arguments: [arg]}] = r.value.object.calls, do: arg.text

    assert names == [[text: "owners/edit"], [text: "owners/show"]]
  end

  test "switches, loops and recursion end" do
    assert Enum.map(paths("switched").returns, & &1.value.text) == [
             [text: "a"],
             [text: "b"],
             [text: "c"]
           ]

    looped = paths("looped")
    refute looped.truncated

    assert looped.returns |> Enum.map(& &1.value.text) |> Enum.uniq() |> Enum.sort() ==
             [[text: "empty"], [text: "none"]]

    assert [%{value: %{type: "java.lang.String"} = unknown}, %{value: %{text: [text: "end"]}}] =
             paths("recursive").returns

    refute Map.has_key?(unknown, :text)
  end

  # `static String m(boolean b) { while (b) { p = new Page("a"); … } return "end"; }`,
  # with `n` pages in the loop, each held by a variable of its own.
  defp pages(n) do
    page = @pkg <> "Page"

    pages =
      for i <- 1..n,
          instruction <- [
            {:new, page},
            :dup,
            {:string, "a"},
            {:invoke, {page, "<init>", "(Ljava/lang/String;)V"}, :special},
            {:store, i}
          ],
          do: instruction

    loop = [{:load, 0}, {:if, 1, :eq, 5 * n + 3}] ++ pages ++ [{:goto, 0}]
    code = loop ++ [{:string, "end"}, {:return, :value}]

    code =
      for {instruction, pc} <- Enum.with_index(code), into: %{}, do: {pc, {instruction, pc + 1}}

    method = %{
      code: code,
      types: Paths.types(code),
      handlers: [],
      lines: [],
      descriptor: "(Z)Ljava/lang/String;",
      static: true
    }

    key = {"m", method.descriptor}
    Paths.scan(%{key => method}, "T", key, MapSet.new())
  end

  test "a loop that creates objects ends, and the work grows with its code" do
    assert %{truncated: false, returns: [%{value: %{text: [text: "end"]}}]} = pages(3)
    [once, twice] = for n <- [10, 20], do: SdmapTest.CallCount.total(Paths, fn -> pages(n) end)
    assert twice < 2.2 * once
  end

  test "the same bytes give the same paths" do
    assert class() == class()
  end
end
