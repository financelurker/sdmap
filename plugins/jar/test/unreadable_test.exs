# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.UnreadableTest do
  # Replaces modules of the analysis for a moment, so nothing else may run.
  use ExUnit.Case, async: false

  import SdmapJar.TestHelper

  alias SdmapJar.Analyzer
  alias SdmapJavaArchive.{Creation, Overwritten, Reflection}

  # No code is known that the analysis fails on: that would be a bug to fix. So for one
  # run `module` is one that fails as `body` says, and is the real one again after it.
  defp with_failing(module, body) do
    {^module, real, file} = :code.get_object_code(module)
    options = Code.compiler_options(ignore_module_conflict: true)

    try do
      Module.create(module, body, __ENV__)
      analyze()
    after
      Code.compiler_options(options)
      :code.purge(module)
      {:module, ^module} = :code.load_binary(module, file, real)
      :code.purge(module)
    end
  end

  defp analyze do
    {:ok, c} = fixture() |> input() |> Analyzer.analyze()
    c
  end

  defp errors(c), do: for(%{severity: :error} = d <- c.diagnostics, do: d)
  defp flow(c, key), do: element(c, key).attributes["control_flow"]
  defp element(c, key), do: Enum.find(c.elements, &(&1.key == key))
  defp without_flow(e), do: %{e | attributes: Map.delete(e.attributes, "control_flow")}

  @list "io.sdmap.sample.owner.OwnerApi#list()Ljava/util/List;"

  # Links that start at the method, without the numbers of the nodes they name.
  defp links(c, key) do
    for %{from: from, type: type, to: to} <- c.links, from == element(c, key).id, do: {type, to}
  end

  test "a step that fails on the code of a method leaves out only its control flow" do
    whole = with_failing(Reflection, quote(do: def(resolve(classes, _services), do: classes)))
    assert errors(whole) == []
    assert length(flow(whole, @list)["nodes"]) == 5

    c =
      with_failing(
        Reflection,
        quote do
          def resolve(classes, _services) do
            for %{name: "io.sdmap.sample.owner.OwnerApi"} = class <- classes,
                %{name: "list", control_flow: %{"truncated" => false}} <- class.methods,
                do: raise(KeyError, key: :a, term: %{})

            classes
          end
        end
      )

    assert [%{code: :unreadable_code, location: %{"method" => @list}} = error] = errors(c)

    assert error.message ==
             "the code of #{@list} is not in the map: SDMap failed on it " <>
               "(KeyError in anonymous fn/2 in SdmapJavaArchive.Reflection.resolve/2)"

    assert flow(c, @list)["truncated"]
    assert without_flow(element(c, @list)) == without_flow(element(whole, @list))
    assert links(c, @list) == links(whole, @list)

    assert for({old, new} <- Enum.zip(whole.elements, c.elements), old != new, do: new.key) ==
             [@list]
  end

  test "a method that the steps of the whole map fail on loses only its control flow" do
    whole = with_failing(Creation, quote(do: def(of(_flow, _steps, _language, _role), do: [])))

    c =
      with_failing(
        Creation,
        quote do
          def of(%{"nodes" => [_, _, _, _, _]}, _steps, _language, _role), do: raise("no role")
          def of(_flow, _steps, _language, _role), do: []
        end
      )

    failed = for %{code: :unreadable_code} = d <- errors(c), do: d.location["method"]
    assert @list in failed

    for {old, new} <- Enum.zip(whole.elements, c.elements), old != new do
      assert new.key in failed
      assert new.attributes["control_flow"]["truncated"]
      assert without_flow(new) == without_flow(old)
    end
  end

  test "a class whose code cannot be read stays as it is declared" do
    whole = analyze()

    c =
      with_failing(
        Overwritten,
        quote do
          def read(instructions, _handlers) do
            for {_pc, {:call, {_, "all", "()Ljava/util/List;"}, _}} <- instructions,
                do: raise("no such variable")

            %{}
          end
        end
      )

    assert [%{message: message} | _] = errors(c)

    assert message ==
             "the code of io.sdmap.sample.owner.OwnerApi is not in the map: " <>
               "SDMap failed on it (RuntimeError in anonymous fn/2 in SdmapJavaArchive.Overwritten.read/2)"

    for %{type: type, key: "io.sdmap.sample.owner.OwnerApi" <> _ = key} = e <- whole.elements do
      assert without_flow(element(c, key)) == without_flow(e)
      if type == "function", do: assert(flow(c, key)["truncated"])
    end
  end

  test "a failure that does not come from the code ends the analysis" do
    fail = quote(do: def(resolve(_classes, _services), do: exit(:timeout)))
    assert catch_exit(with_failing(Reflection, fail)) == :timeout
  end
end
