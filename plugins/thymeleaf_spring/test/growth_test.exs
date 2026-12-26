# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleafSpring.GrowthTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  alias SdmapSdk.Dialect.{Context, Document}
  alias SdmapSdk.{Element, Link}
  alias SdmapThymeleafSpring.{Dialect, Facts}

  @modules [Dialect, Facts]

  test "the calls for n pages of a map with n templates grow with n" do
    assert count(100) / count(50) < 2.5
  end

  defp count(n) do
    context = context(n)
    {:ok, tree} = SdmapHtml.parse(~s(<p th:text="${name}">x</p>))
    entries = [{Dialect, %{}}]
    # Only the functions of a loaded module are counted.
    for m <- @modules, do: Code.ensure_loaded!(m)
    for m <- @modules, do: :erlang.trace_pattern({m, :_, :_}, true, [:call_count])

    try do
      context = SdmapSdk.Dialect.prepare(entries, context)

      for i <- 1..n do
        document = %Document{
          language: "html",
          source: "app",
          item: "p#{i}.html",
          path: "p#{i}.html",
          key: "p#{i}.html",
          tree: tree,
          read: fn _ -> {:error, :not_found} end
        }

        {[{"thymeleaf_spring", _}], []} = SdmapSdk.Dialect.run(entries, document, context)
      end

      Enum.sum(
        for m <- @modules, {name, arity} <- m.module_info(:functions) do
          {:call_count, n} = :erlang.trace_info({m, name, arity}, :call_count)
          n
        end
      )
    after
      for m <- @modules, do: :erlang.trace_pattern({m, :_, :_}, false, [:call_count])
    end
  end

  # Each template is rendered by a handler of its own.
  defp context(n) do
    library =
      Element.new("library", "app", "org.thymeleaf:thymeleaf-spring6",
        attributes: %{"group" => "org.thymeleaf", "artifact" => "thymeleaf-spring6"}
      )

    pages =
      for i <- 1..n do
        template = Element.new("template", "app", "p#{i}.html")
        handler = Element.new("function", "app", "C#m#{i}()V")
        {[template, handler], Link.new("renders", handler.id, template.id)}
      end

    # The library comes last, so that a search for it reads the whole map.
    Context.new(Enum.flat_map(pages, &elem(&1, 0)) ++ [library], Enum.map(pages, &elem(&1, 1)))
  end
end
