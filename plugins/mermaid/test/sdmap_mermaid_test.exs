# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMermaidTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest SdmapMermaid.Markdown

  alias SdmapSdk.{Element, Link}

  @golden Path.expand("golden/sample-app/README.md", __DIR__)

  defp input(elements, links, name \\ "Sample app") do
    %SdmapSdk.Output.Input{
      name: name,
      sources: [%{id: "app", type: "jar", mode: :pinned, snapshot: String.duplicate("0", 64)}],
      elements: elements,
      links: links
    }
  end

  # The sample app with the default views a core derives for it.
  defp sample do
    {elements, links} = SdmapUml.TestHelper.sample_app(:raw)
    layers = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()

    %{
      input(elements, links)
      | views: [
          %{name: "code", layers: layers, abstractions: []},
          %{name: "spring", layers: layers, abstractions: ["spring"]}
        ]
    }
  end

  defp render(input, options \\ %{}) do
    {:ok, files} = SdmapMermaid.render(input, options)
    Enum.map(files, fn {path, content} -> {path, IO.iodata_to_binary(content)} end)
  end

  defp blocks(readme) do
    for [_, text] <- Regex.scan(~r/^```mermaid\n(.*?)^```\n/ms, readme), do: text
  end

  test "matches the golden README for the sample app" do
    {"README.md", actual} = hd(render(sample()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)
    assert actual == File.read!(@golden)
  end

  test "writes every diagram of the README as a file of its own" do
    [{"README.md", readme}, {"across.json", _} | files] = render(sample())
    texts = Enum.map(files, &elem(&1, 1))

    %{elements: elements, links: links, views: views} = sample()

    per_view =
      for v <- views do
        {e, l} = SdmapUml.view(elements, links, v)
        length(SdmapUml.mermaid(SdmapUml.diagrams(e, l)))
      end

    assert length(files) == Enum.sum(per_view) + length(SdmapUml.sequences(elements, links, 1))

    assert Enum.sort(blocks(readme)) == Enum.sort(texts)
    assert Enum.map(files, &elem(&1, 0)) == Enum.sort(Enum.map(files, &elem(&1, 0)))

    for {path, _} <- files do
      assert path =~
               ~r"\Adiagrams/((code|spring)/)?([a-z0-9]+(-[a-z0-9]+)*-)?[0-9a-f]{12}\.mmd\z"

      assert readme =~ "](#{path})"
    end
  end

  test "draws each view on its own, and only the views asked for" do
    [{"README.md", readme} | files] = render(sample())
    assert readme =~ "## spring › sample-app 0.1.0 › Services"
    refute readme =~ "## code › sample-app 0.1.0 › Services"
    assert Enum.any?(files, fn {path, _} -> String.starts_with?(path, "diagrams/spring/") end)

    [{"README.md", only} | files] = render(sample(), %{"views" => ["spring"]})
    refute only =~ "## code"
    refute only =~ "## spring"
    assert only =~ "## sample-app 0.1.0 › Services"
    refute Enum.any?(files, fn {path, _} -> String.starts_with?(path, "diagrams/spring/") end)

    assert {:error, %{code: :unknown_view}} = SdmapMermaid.render(sample(), %{"views" => ["ops"]})
    assert SdmapMermaid.validate_options(%{"views" => []}) != :ok
    assert SdmapMermaid.validate_options(%{"views" => ["code", "code"]}) != :ok
    assert SdmapMermaid.validate_options(%{"views" => ["spring"]}) == :ok
  end

  test "without views from the core, draws the code as it is" do
    %{elements: elements, links: links} = sample()
    [{"README.md", readme} | _] = render(input(elements, links))
    refute readme =~ "Services"
    refute readme =~ "## code"
  end

  test "update_sources gives the file that names the snapshots as render does" do
    old = sample()
    new = %{old | sources: Enum.map(old.sources, &%{&1 | snapshot: String.duplicate("b", 64)})}

    whole = fn input ->
      input
      |> SdmapMermaid.render(%{})
      |> elem(1)
      |> Map.new(fn {p, c} -> {p, IO.iodata_to_binary(c)} end)
    end

    before = whole.(old)
    {:ok, files} = SdmapMermaid.update_sources(new, %{}, &Map.fetch(before, &1))
    changed = Map.new(files, fn {p, c} -> {p, IO.iodata_to_binary(c)} end)

    assert Map.keys(changed) == ["README.md"]
    assert changed != Map.take(before, Map.keys(changed))
    assert Map.merge(before, changed) == whole.(new)
    assert SdmapMermaid.update_sources(new, %{}, fn _path -> :error end) == :render
  end

  test "rendering twice gives the same bytes" do
    assert render(sample()) == render(sample())
  end

  property "the files do not depend on the order of elements and links" do
    base = sample()
    expected = render(base)

    check all(seed <- integer(), max_runs: 10) do
      shuffle = fn list -> Enum.sort_by(list, &:erlang.phash2({&1, seed})) end

      assert render(%{base | elements: shuffle.(base.elements), links: shuffle.(base.links)}) ==
               expected
    end
  end

  test "escapes untrusted names in Markdown" do
    nasty = "[x](javascript:alert(1)) <img src=x onerror=alert(1)> `code` *b* # h\n\n## new"
    artifact = Element.new("artifact", "app", "artifact", name: nasty)
    package = Element.new("namespace", "app", "p", name: nasty, parent: artifact.id)

    class =
      Element.new("unit", "app", "p.C",
        name: nasty,
        parent: package.id,
        attributes: %{"kind" => "class", "fields" => [%{"name" => "f", "type" => "int"}]}
      )

    [{"README.md", readme} | files] = render(input([artifact, package, class], [], nasty))
    assert files != []

    prose = readme |> String.split(~r/^```mermaid\n.*?^```\n/ms) |> Enum.join()
    refute prose =~ "<img"
    refute prose =~ "](javascript"
    refute prose =~ "\n## new"
    refute prose =~ "`code`"

    # Inside the diagrams the names are entity codes.
    for text <- blocks(readme), do: refute(text =~ "<img")
  end

  test "lists what the entries do to a dataset, and what an entry runs after" do
    contract = &%{"contract" => %{"technology" => &1}}

    pay =
      Element.new("operation", "app", "pay",
        name: "POST /pay/{id}",
        attributes: contract.("http")
      )

    new = %{"static" => "x.Status#NEW"}
    paid = %{"static" => "x.Status#PAID"}

    usage = %{
      "accesses" => [%{"entry" => pay.id, "operations" => ["update"]}],
      "fields" => [
        %{"field" => "status", "changes" => [%{"entry" => pay.id, "from" => new, "to" => paid}]}
      ]
    }

    orders =
      Element.new("dataset", "app", "orders",
        name: "orders",
        attributes: Map.put(contract.("sql"), "usage", usage)
      )

    needs = [%{"dataset" => orders.id, "field" => "status", "in" => [new]}]
    link = Link.new("exposes", "code", pay.id, %{"runs_after" => needs})
    [{"README.md", readme} | _] = render(input([orders, pay], [link]))

    assert readme =~ "\n## «sql» orders › accesses\n\n- update: «http» POST /pay/\\{id\\}\n"

    assert readme =~
             "\n## «sql» orders › values of status\n\n- NEW → PAID: «http» POST /pay/\\{id\\}\n"

    assert readme =~
             "\n## «http» POST /pay/\\{id\\} › runs after\n\n" <>
               "- orders.status = NEW: no entry in the map sets it\n\nthe data that"
  end

  test "a line that many entries share names the first of them and how to list all" do
    entries = for n <- 1..6, do: Element.new("operation", "app", "pay#{n}", name: "pay#{n}")
    paid = %{"static" => "x.Status#PAID"}
    changes = for e <- entries, do: %{"entry" => e.id, "from" => %{"any" => true}, "to" => paid}
    reads = for e <- entries, do: %{"entry" => e.id, "operations" => ["read"]}
    fields = [%{"field" => "status", "changes" => changes}]
    usage = %{"accesses" => reads, "fields" => fields}
    orders = Element.new("dataset", "app", "o", name: "o'$(x)", attributes: %{"usage" => usage})

    [{"README.md", readme} | _] = render(input([orders | entries], []))

    for text <- ["read", "any → PAID"] do
      assert readme =~ """
             - #{text}
               - pay1
               - pay2
               - pay3
               - … and 3 more, list them with sdmap query impact #{String.slice(orders.id, 0, 8)} --details
             """
    end
  end

  test "says so when there are no diagrams" do
    [{"README.md", readme}, {"across.json", across}] = render(input([], [], "Empty"))
    assert readme =~ "The map has no diagrams."
    assert across == ~s|{"entries":{},"sequences":{}}|
  end

  test "names the diagram of each entry, and the contracts its flow crosses" do
    files = Map.new(render(sample()))
    %{"entries" => entries, "sequences" => sequences} = JSON.decode!(files["across.json"])
    %{elements: elements, links: links} = sample()

    for d <- SdmapUml.sequences(elements, links, 1) do
      assert Enum.any?(entries[d.entry.id], &(files[&1] == d.text))
    end

    leaves = Enum.flat_map(Map.values(sequences), & &1["leaves"])

    assert Enum.all?(
             leaves,
             &match?(
               [<<_::binary>>, _, <<_::binary>>, _, open, possible]
               when is_boolean(open) and is_boolean(possible),
               &1
             )
           )

    assert Enum.all?(Map.keys(sequences), &Map.has_key?(files, &1))
  end

  test "writes a sequence diagram per entry point, as deep as configured" do
    [{"README.md", readme} | _] = render(sample())
    assert readme =~ "\n## Sequences › GET /owners/\\{id\\}\n"

    show = fn files ->
      [{_, text}] =
        for {path, text} <- files, path =~ ~r"\Adiagrams/get-owners-id-", do: {path, text}

      text
    end

    shallow = show.(render(sample()))
    deep = show.(render(sample(), %{"sequence_depth" => 2}))
    assert shallow =~ "p1->>p2: welcome#40;id: long#41;: String\n"
    refute shallow =~ "findById"
    assert deep =~ "p2->>p3: findById#40;id: long#41;: Optional#60;Owner#62;\n"
  end

  test "checks its options" do
    assert SdmapMermaid.validate_options(%{}) == :ok
    assert SdmapMermaid.validate_options(%{"sequence_depth" => 1}) == :ok
    assert SdmapMermaid.validate_options(%{"sequence_depth" => 20}) == :ok
    assert {:error, [{"/x", _}]} = SdmapMermaid.validate_options(%{"x" => 1})

    for bad <- [0, 21, "2", 1.5, nil] do
      assert {:error, [{"/sequence_depth", "must be an integer from 1 to 20"}]} =
               SdmapMermaid.validate_options(%{"sequence_depth" => bad})
    end
  end

  @ui_golden Path.expand("golden/ui-app/README.md", __DIR__)

  # A small interface: two screens that include a shared navigation, a
  # form whose button leads back, a link without a known next state and a
  # diagnostic.
  defp ui_app do
    app = Element.new("artifact", "app", "app", name: "app 1.0")

    ui = fn kind, order, extra ->
      %{"ui" => Map.merge(%{"kind" => kind, "source_order" => order}, extra)}
    end

    list =
      Element.new("screen", "app", "templates/owners/list.html",
        name: "Owners",
        parent: app.id,
        attributes: ui.("page", 0, %{})
      )

    edit =
      Element.new("screen", "app", "templates/owners/edit.html",
        name: "Edit owner",
        parent: app.id,
        attributes:
          Map.put(ui.("page", 0, %{}), "diagnostics", [
            %{
              "code" => "script_not_analyzed",
              "analyzer" => "html",
              "detail" => "onclick",
              "path" => "BOOT-INF/classes/templates/owners/edit.html",
              "line" => 7,
              "column" => 3
            }
          ])
      )

    nav =
      Element.new("area", "app", "templates/fragments/layout.html > nav",
        name: "nav",
        parent: app.id,
        attributes: ui.("fragment", 0, %{})
      )

    form =
      Element.new("area", "app", edit.key <> " > form owner",
        name: "form owner",
        parent: edit.id,
        attributes: ui.("form", 0, %{})
      )

    field =
      Element.new("ui_element", "app", form.key <> " > field lastName",
        name: "Last name",
        parent: form.id,
        attributes: ui.("field", 0, %{"label" => "Last name"})
      )

    save =
      Element.new("ui_element", "app", form.key <> " > button save",
        name: "Save",
        parent: form.id,
        attributes: ui.("button", 1, %{"label" => "Save"})
      )

    edit_link =
      Element.new("ui_element", "app", list.key <> " > link Edit",
        name: "Edit",
        parent: list.id,
        attributes: ui.("link", 0, %{"label" => "Edit", "repeated" => true})
      )

    help =
      Element.new("ui_element", "app", list.key <> " > link Help",
        name: "Help",
        parent: list.id,
        attributes: ui.("link", 1, %{"label" => "Help"})
      )

    home =
      Element.new("ui_element", "app", nav.key <> " > link Owners",
        name: "Owners",
        parent: nav.id,
        attributes: ui.("link", 0, %{"label" => "Owners"})
      )

    interaction = fn address, outcomes ->
      Element.new("interaction", "app", "web app " <> address,
        name: address,
        attributes: %{
          "contract" => %{
            "concept" => "interaction",
            "technology" => "web",
            "namespace" => "app",
            "address" => address
          },
          "outcomes" => outcomes
        }
      )
    end

    operation = fn address ->
      Element.new("operation", "app", "http app " <> address,
        name: address,
        attributes: %{
          "contract" => %{
            "concept" => "call",
            "technology" => "http",
            "namespace" => "app",
            "address" => address
          }
        }
      )
    end

    unspecified = [%{"name" => "unspecified", "heuristic" => true}]
    i_edit = interaction.("GET /owners/1/edit", unspecified)

    i_save =
      interaction.("POST /owners/1/edit", [
        %{
          "name" => "error",
          "heuristic" => true,
          "feedback" => [%{"kind" => "validation", "side" => "backend", "heuristic" => true}]
        },
        %{"name" => "ok", "heuristic" => true}
      ])

    owner = Element.new("unit", "app", "org.app.Owner", name: "Owner", parent: app.id)
    i_list = interaction.("GET /owners", unspecified)
    i_help = interaction.("GET /help", [])
    op_save = operation.("POST /owners/1/edit")
    op_help = operation.("GET /help")

    class =
      Element.new("unit", "app", "org.app.OwnerController",
        name: "org.app.OwnerController",
        parent: app.id
      )

    method =
      Element.new("function", "app", "org.app.OwnerController#save()",
        name: "save()",
        parent: class.id
      )

    leads = %{"outcomes" => ["unspecified"], "heuristic" => true}

    elements = [
      app,
      list,
      edit,
      nav,
      form,
      field,
      save,
      edit_link,
      help,
      home,
      i_edit,
      i_save,
      i_list,
      i_help,
      op_save,
      op_help,
      class,
      method,
      owner
    ]

    links = [
      Link.new("includes", list.id, nav.id),
      Link.new("includes", edit.id, nav.id),
      Link.new("offers", edit_link.id, i_edit.id),
      Link.new("offers", save.id, i_save.id),
      Link.new("requests", save.id, op_save.id),
      Link.new("exposes", method.id, op_save.id),
      Link.new("offers", help.id, i_help.id),
      Link.new("requests", help.id, op_help.id),
      Link.new("offers", home.id, i_list.id),
      Link.new("leads_to", i_edit.id, edit.id, leads),
      Link.new("leads_to", i_save.id, edit.id, %{"outcomes" => ["error"], "heuristic" => true}),
      Link.new("leads_to", i_save.id, list.id, %{"outcomes" => ["ok"], "heuristic" => true}),
      Link.new("carries", i_save.id, owner.id, %{
        "input" => ["lastName"],
        "name" => "owner",
        "heuristic" => true
      }),
      Link.new("presents", field.id, owner.id, %{
        "edits" => ["lastName"],
        "errors" => ["lastName"],
        "heuristic" => true
      }),
      Link.new("presents", list.id, owner.id, %{"shows" => ["lastName", "pets.name"]}),
      Link.new("presents", edit.id, owner.id, %{"object_errors" => "all"}),
      Link.new("leads_to", i_list.id, list.id, leads)
    ]

    input(elements, links, "UI app")
  end

  test "writes the user interfaces: flow, screens and interactions per group" do
    [{"README.md", readme} | files] = render(ui_app())
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@ui_golden, readme)
    assert readme == File.read!(@ui_golden)

    flows = for {path, text} <- files, String.starts_with?(text, "stateDiagram-v2"), do: path

    assert [
             "diagrams/templates-fragments-" <> _,
             "diagrams/templates-owners-" <> _
           ] = flows

    for path <- flows, do: assert(readme =~ "](#{path})")
  end

  test "the user interfaces do not depend on the order of elements and links" do
    base = ui_app()
    expected = render(base)

    check all(seed <- integer(), max_runs: 10) do
      shuffle = fn list -> Enum.sort_by(list, &:erlang.phash2({&1, seed})) end

      assert render(%{base | elements: shuffle.(base.elements), links: shuffle.(base.links)}) ==
               expected
    end
  end

  test "escapes untrusted names of user interfaces in Markdown and Mermaid" do
    nasty = "[x](javascript:alert(1)) <img src=x> `c` | cell\n## new"
    %{elements: elements} = base = ui_app()

    elements =
      for e <- elements do
        case e.type do
          t when t in ["screen", "area", "ui_element"] ->
            %{e | name: nasty, attributes: put_in(e.attributes, ["ui", "label"], nasty)}

          _ ->
            e
        end
      end

    [{"README.md", readme} | _] = render(%{base | elements: elements})
    prose = readme |> String.split(~r/^```mermaid\n.*?^```\n/ms) |> Enum.join()
    refute prose =~ "<img"
    refute prose =~ "](javascript"
    refute prose =~ "\n## new"
    refute prose =~ "`c`"
    refute prose =~ " | cell"

    for text <- blocks(readme) do
      refute text =~ "<img"
      refute text =~ "\n## new"
    end
  end
end
