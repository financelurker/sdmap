# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUi.GrowthTest do
  # Counts the calls of the functions of modules, in every process.
  use ExUnit.Case, async: false

  import SdmapUi.TestHelper

  alias SdmapSdk.{Element, Link, Ui}
  alias SdmapSpec.{Pattern, PatternPairs}
  alias SdmapUi.Flow

  @modules [Flow, Pattern, PatternPairs]

  test "the calls for n pages, their requests and redirects grow with n" do
    assert count(100) / count(50) < 2.5
  end

  defp count(n) do
    {elements, links} = pages(n)
    # Only the functions of a loaded module are counted.
    for m <- @modules, do: Code.ensure_loaded!(m)
    for m <- @modules, do: :erlang.trace_pattern({m, :_, :_}, true, [:call_count])

    try do
      assert length(Flow.build(elements, links).leads_to) == n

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

  # n pages: each requests POST /r1/7, which POST /r1/{} serves and
  # redirects to /r1/7, where GET /r1/{} shows the page again.
  defp pages(n) do
    artifact = artifact()

    parts =
      for i <- 1..n do
        screen = Ui.screen(artifact, "templates/r#{i}.html", %{kind: "page"})

        template =
          Element.new("template", "app", "templates/r#{i}.html",
            parent: artifact.id,
            attributes: %{"view_name" => "r#{i}"}
          )

        button = Ui.ui_element(screen, "button #{i}", %{kind: "button"})
        save = Ui.interaction(artifact, "web", "shop", "POST /r#{i}/7")
        request = operation("shop", "POST /r#{i}/7")
        {post, get} = {operation("shop", "POST /r#{i}/{}"), operation("shop", "GET /r#{i}/{}")}
        saved = viewing("save#{i}()", %{"kind" => "redirect", "target" => "/r#{i}/7"})
        shown = viewing("show#{i}()", %{"kind" => "view", "target" => "r#{i}"})

        {[screen, template, button, save, request, post, get, saved, shown],
         [
           Link.new("represents", screen.id, template.id),
           Ui.offers(button, save),
           Link.new("requests", button.id, request.id),
           Link.new("matches", min(request.id, post.id), max(request.id, post.id)),
           Link.new("exposes", saved.id, post.id),
           Link.new("exposes", shown.id, get.id)
         ]}
      end

    {[artifact | Enum.flat_map(parts, &elem(&1, 0))], Enum.flat_map(parts, &elem(&1, 1))}
  end

  defp viewing(name, view),
    do: %{method(name) | attributes: %{"spring" => %{"views" => [view]}}}
end
