# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.SharedTest do
  use ExUnit.Case, async: true

  alias SdmapCore.Shared

  # A process that does what it is sent, until it is told to end.
  defp owner do
    spawn_link(fn ->
      receive do
        :end -> :ok
      end
    end)
  end

  defp shared, do: for({{Shared, _} = key, value} <- :persistent_term.get(), do: {key, value})

  defp gone?(value, tries \\ 200) do
    cond do
      Enum.all?(shared(), fn {_, v} -> v != value end) -> true
      tries == 0 -> false
      true -> Process.sleep(10) && gone?(value, tries - 1)
    end
  end

  test "gives the result of a process of its own, shared until it is forgotten" do
    owner = owner()
    {{pid, name} = value, forget} = Shared.apart(fn -> {self(), "forgotten"} end, owner)
    assert pid != self()
    refute Process.alive?(pid)
    assert Enum.any?(shared(), fn {_, v} -> v == value end)

    assert forget.() == :ok
    assert gone?(value)
    assert name == "forgotten"
    send(owner, :end)
  end

  test "what nobody forgets goes with its owner" do
    owner = owner()
    {value, _forget} = Shared.apart(fn -> {:left, make_ref()} end, owner)
    assert Enum.any?(shared(), fn {_, v} -> v == value end)
    send(owner, :end)
    assert gone?(value)
  end

  test "a failure is the caller's, and leaves nothing" do
    assert_raise ArgumentError, "broken", fn ->
      Shared.apart(fn -> raise ArgumentError, "broken" end, self())
    end

    assert catch_throw(Shared.apart(fn -> throw(:stop) end, self())) == :stop
  end
end
