# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.UnreadableTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Unreadable
  alias SdmapSdk.Parallel

  doctest Unreadable

  @place "ArgumentError in anonymous fn/2 in SdmapJavaArchive.UnreadableTest.raising/1"

  # `count` classes with two methods each, whose code is one call.
  defp classes(count) do
    for c <- 1..count do
      call = %{"kind" => "call", "method" => "p.X#go()V"}
      flow = %{"nodes" => [call], "edges" => [], "regions" => [], "truncated" => false}
      method = &%{name: &1, descriptor: "()V", control_flow: flow}
      %{name: "p.C#{c}", methods: [method.("a"), method.("b")]}
    end
  end

  # The number of nodes that are calls, each counted in `seen`; `fail` may end it.
  defp step(seen, fail) do
    fn classes ->
      for c <- classes, m <- c.methods, %{"kind" => "call"} <- m.control_flow["nodes"] do
        :counters.add(seen, 1, 1)
        fail.({c.name, m.name})
      end
      |> length()
    end
  end

  defp run(classes, fail) do
    seen = :counters.new(1, [])
    {Unreadable.run(classes, step(seen, fail)), :counters.get(seen, 1)}
  end

  defp raising(refs), do: &if(&1 in refs, do: raise(ArgumentError, "no such node"))

  test "without a failure the step runs once, on the classes as they are" do
    classes = classes(4)
    assert run(classes, raising([])) == {{8, []}, 8}
  end

  test "only the control flow of the method with the code is cut" do
    classes = classes(40)
    {{result, failures}, _seen} = run(classes, raising([{"p.C7", "b"}, {"p.C31", "a"}]))

    assert result == 78

    assert failures == [
             %{code: "p.C7#b()V", place: @place},
             %{code: "p.C31#a()V", place: @place}
           ]

    left = Unreadable.without(classes, failures)
    changed = for {old, new} <- Enum.zip(classes, left), old != new, do: {old, new}
    assert [{%{methods: [a, b]}, %{methods: [a, cut]}}, {_, %{name: "p.C31"}}] = changed
    assert cut == %{b | control_flow: Unreadable.cut()}
  end

  test "looking for the method reads the code at most four times, however much there is" do
    for n <- [64, 128, 256], at <- [1, div(n, 2), n] do
      {{_, [_]}, seen} = run(classes(n), raising([{"p.C#{at}", "b"}]))
      assert seen <= 4 * 2 * n
    end
  end

  test "a failure of several methods together, or of all, stays one of the step" do
    both = fn classes ->
      calls = for c <- classes, m <- c.methods, m.control_flow["truncated"] == false, do: c.name
      if length(calls) > 1, do: raise("too many"), else: calls
    end

    assert_raise RuntimeError, "too many", fn -> Unreadable.run(classes(3), both) end
    assert_raise ArgumentError, fn -> run(classes(200), fn _ -> raise ArgumentError end) end
  end

  describe "what does not depend on the content ends the step" do
    for {name, fail} <- [
          {"the limit of the system", quote(do: fn -> :erlang.error(:system_limit) end)},
          {"a timeout",
           quote(do: fn -> Task.await(Task.async(fn -> Process.sleep(:infinity) end), 1) end)},
          {"a process that is killed",
           quote(do: fn -> Parallel.map([1], nil, fn _, _ -> Process.exit(self(), :kill) end) end)},
          {"a process that ends", quote(do: fn -> exit(:gone) end)}
        ] do
      test name do
        Process.flag(:trap_exit, true)
        fail = unquote(fail)
        classes = classes(3)
        seen = :counters.new(1, [])

        ended =
          try do
            Unreadable.run(classes, step(seen, fn _ -> fail.() end))
          catch
            kind, reason -> {:ended, kind, reason}
          end

        assert {:ended, _, _} = ended
        # It was not tried again.
        assert :counters.get(seen, 1) == 1
      end
    end
  end

  test "an exception in a process that the step starts counts as its own" do
    step = fn classes ->
      Parallel.map(classes, nil, fn c, _ ->
        if c.name == "p.C2" and hd(c.methods).control_flow["truncated"] == false,
          do: raise(ArgumentError, "no such node"),
          else: c.name
      end)
    end

    assert {["p.C1", "p.C2", "p.C3"], [%{code: "p.C2#a()V"}]} =
             Unreadable.run(classes(3), step)
  end
end
