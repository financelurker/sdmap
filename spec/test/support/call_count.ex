# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapTest.CallCount do
  @moduledoc """
  Counts the calls of functions, for tests of how an algorithm grows: run it
  on inputs of size N and 2N and compare the counts. Unlike times, they do
  not depend on the machine. The calls of all processes count, so a test
  that uses it is `async: false`: no other test may run beside it.

  The tests of all projects load it with `Code.require_file/2`.
  """

  @doc "How often `fun` calls functions of `modules`, in all processes."
  def total(modules, fun) do
    {_result, counts} = by_function(modules, fun)
    counts |> Map.values() |> Enum.sum()
  end

  @doc "The result of `fun` and the calls of each function `{module, name, arity}`."
  def by_function(modules, fun) do
    modules = List.wrap(modules)
    # Only the functions of a loaded module are counted.
    Enum.each(modules, &Code.ensure_loaded!/1)

    trace = fn on ->
      for m <- modules, do: :erlang.trace_pattern({m, :_, :_}, on, [:call_count])
    end

    trace.(true)

    try do
      result = fun.()

      counts =
        for m <- modules,
            {name, arity} <- m.module_info(:functions),
            {:call_count, n} when is_integer(n) <-
              [:erlang.trace_info({m, name, arity}, :call_count)],
            into: %{},
            do: {{m, name, arity}, n}

      {result, counts}
    after
      trace.(false)
    end
  end
end
