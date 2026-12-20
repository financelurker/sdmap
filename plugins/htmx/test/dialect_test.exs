# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtmx.DialectTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapHtmx.Dialect
  alias SdmapSdk.Dialect.{Address, Context, Document, Result, UiDiagnostic}

  doctest SdmapHtmx

  @fixture Path.expand("fixtures/owner-details.html", __DIR__)

  defp document(html) do
    {:ok, tree} = SdmapHtml.parse(html)

    %Document{
      language: "html",
      source: "app",
      item: "artifact",
      path: "BOOT-INF/classes/templates/p.html",
      key: "templates/p.html",
      tree: tree
    }
  end

  defp run(html) do
    {[{"htmx", result}], []} =
      SdmapSdk.Dialect.run([{Dialect, %{}}], document(html), Context.new([], []))

    result
  end

  # The node's id attribute, for readable assertions.
  defp ids(html) do
    {:ok, tree} = SdmapHtml.parse(html)

    for %SdmapHtml.Element{} = el <- SdmapHtml.Tree.nodes(tree),
        into: %{},
        do: {el.id, SdmapHtml.Tree.attribute(el, "id")}
  end

  setup_all do
    html = File.read!(@fixture)
    %{html: html, result: run(html), ids: ids(html)}
  end

  test "claims the prefixes of htmx and has no options" do
    assert Dialect.prefixes() == ["data-hx-", "hx-"]
    assert Dialect.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = Dialect.validate_options(%{"x" => 1})
  end

  test "request attributes replace the node's request, with hints", %{result: r, ids: ids} do
    addresses =
      for a <- r.addresses,
          do: {ids[a.node], a.namespace, a.address, a.mode, a.offer, a.hints}

    main = %{"target" => "#main", "swap" => "innerHTML"}

    assert Enum.sort(addresses) ==
             Enum.sort([
               {"visits", nil, "GET /owners/{}/visits", :replaces, true,
                %{"event" => "click", "target" => "#visits-table", "swap" => "outerHTML"}},
               {"note", nil, "POST /owners/notes", :replaces, true,
                Map.put(main, "event", "submit")},
               {"search", nil, "GET /owners/search", :replaces, true,
                Map.put(main, "event", "keyup")},
               {"clock", nil, "GET /clock", :replaces, false, main},
               {"stats", nil, "GET /stats", :replaces, false, main},
               {"remove", nil, "DELETE /owners/1", :replaces, true,
                Map.put(main, "event", "click")},
               {"put", "api.example.com", "PUT /v1/owners", :replaces, true, %{}},
               {"put", nil, "PATCH /owners/1", :replaces, true, Map.put(main, "event", "click")}
             ])
  end

  test "URLs that are no path of the application are unresolved", %{result: r, ids: ids} do
    unresolved =
      for %UiDiagnostic{code: "unresolved_address"} = d <- r.diagnostics,
          do: {ids[d.node], d.detail}

    assert Enum.sort(unresolved) == [{"empty", "hx-post"}, {"rel", "hx-get"}, {"tpl", "hx-get"}]
  end

  test "handlers are scripts it does not read; unknown attributes are reported once",
       %{result: r, ids: ids} do
    scripts =
      for %UiDiagnostic{code: "script_not_analyzed"} = d <- r.diagnostics,
          do: {ids[d.node], d.detail, d.line}

    assert Enum.sort(scripts) == [
             {"toggle", "hx-on--after-request", 24},
             {"toggle", "hx-on:click", 24}
           ]

    unknown =
      for %UiDiagnostic{code: "unknown_dialect_attribute"} = d <- r.diagnostics, do: d.detail

    assert Enum.sort(unknown) == ["data-hx-magic", "hx-magic", "hx-magic2"]
  end

  test "a document without htmx gives an empty result" do
    assert run("<a href=\"/x\">X</a>") == %Result{}
  end

  test "never copies code or values" do
    r = run(File.read!(@fixture))
    text = inspect(r)
    refute text =~ "toggle()"
    refute text =~ "key=x"
    refute text =~ "Sure?"
  end

  property "the result does not depend on the order of attributes" do
    html = File.read!(@fixture)
    expected = run(html)

    check all(seed <- integer(), max_runs: 10) do
      :rand.seed(:exsss, {seed, seed, seed})
      doc = document(html)

      shuffled =
        update_in(doc.tree.children, fn children ->
          Enum.map(children, &shuffle_attributes/1)
        end)

      {[{"htmx", result}], []} =
        SdmapSdk.Dialect.run([{Dialect, %{}}], shuffled, Context.new([], []))

      assert result.addresses |> Enum.map(&Map.from_struct/1) |> Enum.sort() ==
               expected.addresses |> Enum.map(&Map.from_struct/1) |> Enum.sort()
    end
  end

  defp shuffle_attributes(%SdmapHtml.Element{} = el),
    do: %{
      el
      | attributes: Enum.shuffle(el.attributes),
        children: Enum.map(el.children, &shuffle_attributes/1)
    }

  defp shuffle_attributes(node), do: node

  test "address structs carry the defaults of the SDK" do
    assert %Address{node: 1, technology: "http", address: "GET /"}.offer
  end
end
