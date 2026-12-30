# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapJavaArchive.ConditionsGrowthTest do
  # Counts calls in all processes.
  use ExUnit.Case, async: false

  alias SdmapJavaArchive.{ControlFlow, DataFlow}

  # `static void m(A a) { a = f(a, a); if (a == null) {} … }`, `n` times,
  # without the names of variables: each value is made of the one before,
  # twice.
  defp build(n) do
    f = {"T", "f", "(LA;LA;)LA;"}

    {instructions, code} =
      Enum.flat_map(0..(n - 1), fn i ->
        to = 6 * i + 6

        [
          {{:load, 0}, {:load, 0}},
          {{:load, 0}, {:load, 0}},
          {{:call, f, :static}, {:invoke, f, :static}},
          {{:store, 0}, {:store, 0}},
          {{:load, 0}, {:load, 0}},
          {{:if, :null, :eq, to}, {:if, 1, :eq, to}}
        ]
      end)
      |> Kernel.++([{:return, {:return, :void}}])
      |> Enum.with_index()
      |> Enum.map(fn {{i, path}, pc} -> {{pc, i}, {pc, {path, pc + 1}}} end)
      |> Enum.unzip()

    flow = %{code: Map.new(code), descriptor: "(LA;)V", static: true}
    ControlFlow.build(instructions, 6 * n + 1, [], [], [], false, flow)
  end

  test "the texts of conditions stay short, and the work grows with the method" do
    texts = for %{"kind" => "decision"} = d <- build(12)["nodes"], do: d["condition"]
    assert "f(arg1, arg1) != null" in texts
    assert "f(f(arg1, arg1), f(arg1, arg1)) != null" in texts
    assert texts |> Enum.map(&String.length/1) |> Enum.max() <= 200

    [once, twice] =
      for n <- [100, 200],
          do: SdmapTest.CallCount.total([ControlFlow, DataFlow], fn -> build(n) end)

    assert twice < 2.2 * once
  end

  # `try { a = 0; b = 1; … } catch …`: a variable of its own for each.
  defp guarded(n) do
    code =
      for i <- 0..(n - 1), {instruction, k} <- [{{:int, i}, 0}, {{:store, i}, 1}], into: %{} do
        {2 * i + k, {instruction, 2 * i + k + 1}}
      end

    blocks = [
      %{pcs: Enum.to_list(0..(2 * n - 1)), next: [], caught: [{1, 0, 2 * n}]},
      %{pcs: [], next: [], caught: []}
    ]

    DataFlow.uses(blocks, code, "()V", true)
  end

  test "what a handler knows of the variables grows with the code that it guards" do
    [once, twice] =
      for n <- [200, 400], do: SdmapTest.CallCount.total([DataFlow], fn -> guarded(n) end)

    assert twice < 2.2 * once
  end
end
