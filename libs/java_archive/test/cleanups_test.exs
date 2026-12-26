# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.CleanupsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{ClassFile, Cleanups, Zip}

  # Classes built by javac from test/fixtures/control-flow/src (build.sh).
  @jar Path.expand("fixtures/control-flow/control-flow.jar", __DIR__)

  setup_all do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "io/sdmap/flow/Cleanups.class"))
    {:ok, bytes} = Zip.read(jar, entry)
    {:ok, class} = ClassFile.parse(bytes, control_flow: true)
    %{flows: Map.new(class.methods, &{&1.name, &1.control_flow})}
  end

  # The copies of each cleanup, by what their nodes are.
  defp copies(flow) do
    for %{"copies" => copies} <- Map.get(flow, "cleanups", []) do
      for copy <- copies, do: Enum.map(copy, &name(Enum.at(flow["nodes"], &1)))
    end
  end

  defp name(%{"kind" => "call", "method" => key}),
    do: key |> String.split(["#", "("]) |> Enum.at(1)

  defp name(%{"kind" => kind}), do: kind

  test "finds the copies of a finally block: after the try, after each catch, in the handler", %{
    flows: f
  } do
    assert copies(f["simple"]) == [[["b"], ["b"]]]
    assert copies(f["caught"]) == [[["c"], ["c"], ["c"]]]
  end

  test "finds the copy before a return, with a loop and other variables", %{flows: f} do
    assert [[copy, copy, copy]] = copies(f["returned"])
    assert Enum.sort(copy) == ["b", "c", "decision", "decision", "merge", "p"]
  end

  test "finds the copies of nested blocks", %{flows: f} do
    assert copies(f["nested"]) == [[["b"], ["b"]], [["c"], ["c"]]]
  end

  test "finds the close() of a resource, without the check that javac adds", %{flows: f} do
    assert [[["close"], ["close", "addSuppressed", "merge"]]] = copies(f["resource"])
    assert [[["close"], ["close", "addSuppressed", "merge"]]] = copies(f["perhaps"])

    # Two resources, and a way out that returns: only the source's own condition.
    assert [inner, outer] = copies(f["opened"])
    assert Enum.map(inner ++ outer, &hd/1) == List.duplicate("close", 6)
    assert Enum.count(f["opened"]["nodes"], &(&1["kind"] == "decision")) == 1
  end

  test "a check for null in a finally block of the source stays", %{flows: f} do
    assert [[["decision", "close"], ["decision", "close"]]] =
             copies(f["checked"]) |> Enum.map(fn c -> Enum.map(c, &(&1 -- ["merge"])) end)
  end

  test "code that looks alike but is no copy stays", %{flows: f} do
    assert copies(f["rethrown"]) == []
    assert copies(f["locked"]) == []
    assert copies(f["p"]) == []
  end

  test "code without the shape of javac has no copies" do
    code = [{0, :other}, {1, :return}, {2, {:store, 1}}, {3, {:load, 1}}, {4, :return}]
    assert Cleanups.read(code, [{0, 1, 2, nil}]) == {[], code}
    assert Cleanups.read([], []) == {[], []}
  end
end
