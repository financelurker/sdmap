# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapThymeleaf.GrowthTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  alias SdmapSdk.Dialect.{Context, Document}
  alias SdmapSdk.Element
  alias SdmapThymeleaf.{Dialect, Expand}

  @modules [Dialect, Expand]

  test "the calls for n pages of a map with n templates grow with n" do
    assert count(100) / count(50) < 2.5
  end

  defp count(n) do
    context = context(n)
    {:ok, tree} = SdmapHtml.parse(~s(<p th:text="${name}">x</p>))
    entries = [{Dialect, %{}}]

    SdmapTest.CallCount.total(@modules, fn ->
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

        SdmapSdk.Dialect.self_closing?(entries, "html", document.key, context)
        {document, _, []} = SdmapSdk.Dialect.expand(entries, document, context)
        {[{"thymeleaf", _}], []} = SdmapSdk.Dialect.run(entries, document, context)
      end
    end)
  end

  defp context(n) do
    for i <- 1..n do
      Element.new("template", "app", "p#{i}.html", attributes: %{"view_name" => "p#{i}"})
    end
    |> Context.new([])
  end
end
