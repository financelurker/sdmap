# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleaf.DialectTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.Dialect.{Address, Binding, Context, Document, Include, Mark, Result}
  alias SdmapThymeleaf.Dialect

  doctest SdmapThymeleaf
  doctest SdmapThymeleaf.Expressions
  doctest SdmapThymeleaf.Messages

  @fixtures Path.expand("fixtures/petclinic", __DIR__)
  @golden Path.expand("golden/petclinic.txt", __DIR__)
  @root "BOOT-INF/classes/"
  @options %{"messages" => ["messages/messages"]}

  # The fixture's files by their path in the artifact.
  defp files do
    for path <- Path.wildcard(Path.join(@fixtures, "**/*")),
        File.regular?(path),
        into: %{},
        do: {@root <> Path.relative_to(path, @fixtures), File.read!(path)}
  end

  defp document(key, files \\ files()) do
    path = @root <> key
    {:ok, tree} = SdmapHtml.parse(Map.fetch!(files, path))

    %Document{
      language: "html",
      source: "app",
      item: "artifact",
      path: path,
      key: key,
      tree: tree,
      read: fn name -> if b = files[name], do: {:ok, b}, else: {:error, :not_found} end
    }
  end

  # A context as the dialect gets it.
  defp prepared(elements) do
    context = Context.new(elements, [], @options)
    %{context | prepared: Dialect.prepare(context)}
  end

  defp templates do
    for {@root <> key, _} <- files(), String.ends_with?(key, ".html"), do: key
  end

  defp run(key, options \\ @options) do
    {[{"thymeleaf", result}], []} =
      SdmapSdk.Dialect.run([{Dialect, options}], document(key), Context.new([], []))

    result
  end

  defp node(key, fun) do
    document(key).tree |> SdmapHtml.Tree.nodes() |> Enum.find(fun) |> Map.fetch!(:id)
  end

  defp with_attribute(key, name, value),
    do:
      node(
        key,
        &(is_struct(&1, SdmapHtml.Element) and SdmapHtml.Tree.attribute(&1, name) == value)
      )

  test "the pet clinic matches the golden file" do
    actual =
      Enum.map_join(Enum.sort(templates()), fn key ->
        "# #{key}\n" <> inspect(run(key), pretty: true, limit: :infinity) <> "\n"
      end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  describe "fragments" do
    test "a layout is a fragment document with a slot for the caller's content" do
      r = run("templates/fragments/layout.html")
      assert r.fragment_document
      assert [%{name: "layout"}] = r.fragments
      assert r.includes == []
      assert r.diagnostics == []
    end

    test "a file of fragments is a fragment document; a page with one is not" do
      assert run("templates/fragments/forms.html").fragment_document

      assert Enum.map(run("templates/fragments/forms.html").fragments, & &1.name) ==
               ["buttons", "delete"]

      edge = run("templates/owners/edge.html")
      refute edge.fragment_document
      assert Enum.map(edge.fragments, & &1.name) == ["local"]
    end

    test "pages include the layout by its key" do
      assert [%Include{document: "templates/fragments/layout.html", fragment: "layout"} = i] =
               run("templates/owners/findOwners.html").includes

      assert i.mode == :replace and i.conditional == false
    end

    test "includes keep their mode and condition; unresolvable ones are reported" do
      r = run("templates/owners/edge.html")

      assert [
               %Include{fragment: "buttons", mode: :replace, conditional: false},
               %Include{fragment: "delete", mode: :insert, conditional: true}
             ] = r.includes

      details = for d <- r.diagnostics, d.code == "unresolved_fragment", do: d.detail
      assert details == ["~{fragments/forms :: #main}", "${content}"]
    end

    test "prefix and suffix make the key" do
      r = run("templates/owners/findOwners.html", %{"prefix" => "ui/", "suffix" => ".htm"})
      assert [%Include{document: "ui/fragments/layout.htm"}] = r.includes
    end
  end

  describe "addresses" do
    test "link expressions replace the markup's addresses" do
      r = run("templates/owners/ownersList.html")
      a = with_attribute("templates/owners/ownersList.html", "th:text", "${owner.firstName}")

      assert %Address{address: "GET /owners/{}", mode: :replaces, heuristic: false} =
               Enum.find(r.addresses, &(&1.node == a))

      # A link that only th:href makes one.
      assert %Mark{kind: "link", repeated: true} = Enum.find(r.marks, &(&1.node == a))
    end

    test "forms send with their method, _method and the buttons' own" do
      key = "templates/owners/edge.html"
      r = run(key)
      by_node = Map.new(r.addresses, &{&1.node, &1})
      form = node(key, &(is_struct(&1, SdmapHtml.Element) and &1.name == "form" and &1.id > 0))

      assert by_node[with_attribute(key, "th:action", "@{/owners/{id}/pets(id=${owner.id})}")] ==
               %Address{
                 node: form,
                 technology: "http",
                 address: "PUT /owners/{}/pets",
                 mode: :replaces
               }

      assert by_node[with_attribute(key, "th:formmethod", "get")].address == "GET /owners/preview"

      delete = with_attribute("templates/fragments/forms.html", "th:method", "delete")

      assert [%Address{node: ^delete, address: "DELETE /owners/{}/delete"}] =
               run("templates/fragments/forms.html").addresses

      assert by_node[with_attribute(key, "th:href", "@{~/admin}")].address == "GET /admin"

      external = by_node[with_attribute(key, "th:href", "@{https://docs.example.com/pets?q=1}")]
      assert external.namespace == "docs.example.com" and external.address == "GET /pets"
    end

    test "th:attr sets addresses, a written th:href wins; a text literal is a path" do
      key = "templates/attr.html"

      html = """
      <div>
        <a id="attr" th:attr="href=@{/vets.html}, title=\#{reload}">Reload</a>
        <a id="both" th:href="@{/owners}" th:attr="href=@{/vets.html}">Owners</a>
        <a id="literal" th:href="@{'/vets.html?page=1'}">First</a>
      </div>
      """

      files = Map.put(files(), @root <> key, html)

      {[{"thymeleaf", result}], []} =
        SdmapSdk.Dialect.run([{Dialect, @options}], document(key, files), Context.new([], []))

      ids =
        for e <- SdmapHtml.Tree.nodes(document(key, files).tree),
            is_struct(e, SdmapHtml.Element),
            id = SdmapHtml.Tree.attribute(e, "id"),
            id != nil,
            into: %{},
            do: {id, e.id}

      by_node = Map.new(result.addresses, &{&1.node, &1.address})

      assert by_node == %{
               ids["attr"] => "GET /vets.html",
               ids["both"] => "GET /owners",
               ids["literal"] => "GET /vets.html"
             }

      assert result.diagnostics == []
    end

    test "templates are read with /> closing every element" do
      c = prepared([])
      assert Dialect.self_closing?("templates/owners/x.html", c)
      refute Dialect.self_closing?("static/x.html", c)

      assert Dialect.self_closing?("views/x.htm", %{
               c
               | options: %{"prefix" => "views/", "suffix" => ".htm"}
             })

      # A template of the map with a view name, such as below another prefix.
      t =
        SdmapSdk.Element.new("template", "app", "views/x.html", attributes: %{"view_name" => "x"})

      assert Dialect.self_closing?("views/x.html", prepared([t]))
    end

    test "a fragment's template is found by its view name in the map" do
      files = %{
        (@root <> "views/p.html") => ~s[<div th:replace="~{fragments/nav :: nav ('X')}"></div>],
        (@root <> "views/fragments/nav.html") =>
          ~s[<nav th:fragment="nav (t)"><a th:href="@{/x}">X</a></nav>]
      }

      templates =
        for {key, view} <- [{"views/p.html", "p"}, {"views/fragments/nav.html", "fragments/nav"}],
            do: SdmapSdk.Element.new("template", "app", key, attributes: %{"view_name" => view})

      context = Context.new(templates, [])
      doc = document("views/p.html", files)

      {[{"thymeleaf", r}], []} = SdmapSdk.Dialect.run([{Dialect, @options}], doc, context)
      assert [%Include{document: "views/fragments/nav.html", fragment: "nav"}] = r.includes

      {:ok, tree, []} = Dialect.expand(doc, prepared(templates))

      assert [%SdmapHtml.Element{origin: "BOOT-INF/classes/views/fragments/nav.html"}] =
               SdmapHtml.Tree.elements(%{doc.tree | children: tree.children}, "nav")
    end

    test "what needs evaluating is an unresolved address with the expression" do
      details =
        for d <- run("templates/owners/edge.html").diagnostics,
            d.code == "unresolved_address",
            do: d.detail

      assert details == ["${url}", "@{|/pets/${pet.id}|}", "${link}"]

      [d] = run("templates/owners/ownerDetails.html").diagnostics
      assert d.detail == "@{__${owner.id}__/pets/new}"
    end
  end

  describe "marks and bindings" do
    test "message keys get the text of the default bundle, if it has them" do
      key = "templates/owners/edge.html"
      marks = Map.new(run(key).marks, &{&1.node, &1})

      assert %Mark{label_key: "save", label: "Save"} =
               marks[with_attribute(key, "th:value", "\#{save}")]

      assert %Mark{label_key: "missing.key", label: nil} =
               marks[with_attribute(key, "th:text", "\#{missing.key}")]

      # Without the configured bundle, there is no text: the key names the
      # node, and an integration may give the text.
      default = Map.new(run(key, %{}).marks, &{&1.node, &1})

      assert %Mark{label_key: "save", label: nil} =
               default[with_attribute(key, "th:value", "\#{save}")]
    end

    test "inline expressions make a link's text dynamic; th:inline=\"none\" keeps it" do
      key = "templates/pages.html"

      html = """
      <div>
        <a id="only" href="/a">[[${i}]]</a>
        <a id="mixed" href="/b">Page [[${i}]] of [(${n})]</a>
        <a id="plain" href="/c">Next</a>
        <p th:inline="none"><a id="literal" href="/d">[[${i}]]</a></p>
      </div>
      """

      files = Map.put(files(), @root <> key, html)

      {[{"thymeleaf", result}], []} =
        SdmapSdk.Dialect.run([{Dialect, @options}], document(key, files), Context.new([], []))

      tree = document(key, files).tree
      marks = Map.new(result.marks, &{&1.node, &1})

      id = fn value ->
        tree
        |> SdmapHtml.Tree.nodes()
        |> Enum.find(
          &(is_struct(&1, SdmapHtml.Element) and SdmapHtml.Tree.attribute(&1, "id") == value)
        )
        |> Map.fetch!(:id)
      end

      assert %Mark{dynamic_text: true, label: nil} = marks[id.("only")]
      assert %Mark{dynamic_text: true, label: "Page of"} = marks[id.("mixed")]
      refute Map.has_key?(marks, id.("plain"))
      refute Map.has_key?(marks, id.("literal"))
    end

    test "a label's message names its field" do
      key = "templates/owners/createOrUpdateOwnerForm.html"
      field = with_attribute(key, "th:field", "*{telephone}")
      mark = Enum.find(run(key).marks, &(&1.node == field))
      assert mark.label_key == "telephone" and mark.label == "Telephone"
    end

    test "conditions and repetition hold for everything inside, up to the fragment" do
      key = "templates/owners/edge.html"
      marks = Map.new(run(key).marks, &{&1.node, &1})
      pet = with_attribute(key, "th:href", "@{|/pets/${pet.id}|}")
      assert %Mark{conditional: true, repeated: true} = marks[pet]
      docs = with_attribute(key, "th:href", "@{https://docs.example.com/pets?q=1}")
      assert %Mark{conditional: true, repeated: nil} = marks[docs]
      admin = with_attribute(key, "th:href", "@{~/admin}")
      assert %Mark{kind: "link", conditional: nil, repeated: nil} = marks[admin]
    end

    test "th:object and th:field bind by name" do
      key = "templates/owners/findOwners.html"

      assert [
               %Binding{kind: "object", name: "owner", expression: "${owner}"},
               %Binding{kind: "field", name: "lastName", expression: "*{lastName}"}
             ] = Enum.sort_by(run(key).bindings, & &1.node)
    end
  end

  describe "expansion" do
    @menu """
    <html><body>
      <ul th:remove="all">
        <li th:fragment="item (link,text)"><a th:href="@{__${link}__}"><span th:text="${text}">T</span></a></li>
      </ul>
      <ul>
        <li id="home" th:replace="~{::item ('/owners/find',\#{findOwners})}">x</li>
        <li id="dyn" th:replace="~{::item (${url},\#{findOwners})}">y</li>
        <li id="in" th:insert="~{fragments/forms :: field ('lastName','text')}">z</li>
      </ul>
    </body></html>
    """

    @forms """
    <form><div th:fragment="field (name, type)">
      <label th:for="${name}" th:text="\#{lastName}">L</label>
      <div th:switch="${type}">
        <input th:case="'text'" th:field="*{__${name}__}" />
        <input th:case="'date'" type="date" th:field="*{__${name}__}" />
      </div>
    </div></form>
    """

    defp expanded(key, files) do
      {:ok, tree, diagnostics} = Dialect.expand(document(key, files), prepared([]))
      {%{document(key, files) | tree: tree}, diagnostics}
    end

    defp files_with(pairs),
      do: Enum.reduce(pairs, files(), fn {k, v}, acc -> Map.put(acc, @root <> k, v) end)

    test "a call with constant arguments is replaced by the fragment, with them in place" do
      files =
        files_with([{"templates/m.html", @menu}, {"templates/fragments/forms.html", @forms}])

      {doc, []} = expanded("templates/m.html", files)
      nodes = SdmapHtml.Tree.nodes(doc.tree)
      assert Enum.map(nodes, & &1.id) == Enum.to_list(0..(length(nodes) - 1))

      {[{"thymeleaf", r}], []} =
        SdmapSdk.Dialect.run([{Dialect, @options}], doc, Context.new([], []))

      [a] =
        for %SdmapHtml.Element{name: "a", origin: nil} = a <- nodes, a.line == 3, a.id > 6, do: a

      assert Enum.any?(r.addresses, &(&1.node == a.id and &1.address == "GET /owners/find"))
      span = hd(for %SdmapHtml.Element{name: "span"} = sp <- a.children, do: sp)
      assert Enum.any?(r.marks, &(&1.node == span.id and &1.label == "Find owners"))
      assert [%{name: "item"}] = r.fragments
      refute Enum.any?(r.diagnostics, &(&1.code == "unresolved_address"))

      # A call with an argument to evaluate stays an include.
      assert [%{fragment: "item"}] = Enum.filter(r.includes, &(&1.document == "templates/m.html"))
    end

    test "th:insert puts the fragment of another file inside, located there" do
      files =
        files_with([{"templates/m.html", @menu}, {"templates/fragments/forms.html", @forms}])

      {doc, []} = expanded("templates/m.html", files)
      nodes = SdmapHtml.Tree.nodes(doc.tree)

      host =
        Enum.find(
          nodes,
          &(is_struct(&1, SdmapHtml.Element) and SdmapHtml.Tree.attribute(&1, "id") == "in")
        )

      refute SdmapHtml.Tree.attribute?(host, "th:insert")
      [%SdmapHtml.Element{name: "div", origin: origin} = div] = host.children
      assert origin == @root <> "templates/fragments/forms.html"
      refute SdmapHtml.Tree.attribute?(div, "th:fragment")

      # The switch keeps the text field, which no longer depends on it.
      inputs = for %SdmapHtml.Element{name: "input"} = i <- nodes, do: i
      assert [%{attributes: attributes}] = inputs
      assert Enum.map(attributes, &{&1.name, &1.value}) == [{"th:field", "*{lastName}"}]

      {[{"thymeleaf", r}], []} =
        SdmapSdk.Dialect.run([{Dialect, @options}], doc, Context.new([], []))

      [input] = inputs
      assert %Binding{name: "lastName"} = Enum.find(r.bindings, &(&1.node == input.id))
      assert Enum.any?(r.marks, &(&1.node == input.id and &1.label == "Last Name"))
    end

    test "calls beyond the depth limit stay, with limit_exceeded" do
      html = ~s[<div th:fragment="f (x)"><p th:replace="~{::f ('a')}"></p></div>]
      {doc, diagnostics} = expanded("templates/r.html", files_with([{"templates/r.html", html}]))

      assert length(for %SdmapHtml.Element{name: "div"} <- SdmapHtml.Tree.nodes(doc.tree), do: 1) ==
               9

      assert [%{code: "limit_exceeded", detail: "fragment_depth_limit_exceeded", node: node}] =
               diagnostics

      assert %SdmapHtml.Element{name: "p"} =
               Enum.find(SdmapHtml.Tree.nodes(doc.tree), &(&1.id == node))
    end

    test "expanding is deterministic and leaves documents without calls alone" do
      files =
        files_with([{"templates/m.html", @menu}, {"templates/fragments/forms.html", @forms}])

      assert expanded("templates/m.html", files) == expanded("templates/m.html", files)
      key = "templates/owners/findOwners.html"
      assert {%{tree: tree}, []} = expanded(key, files())
      assert tree == document(key).tree
    end
  end

  test "unknown attributes are reported once per name, handlers as scripts" do
    r = run("templates/owners/edge.html")

    assert for(d <- r.diagnostics, d.code == "unknown_dialect_attribute", do: d.detail) ==
             ["th:bogus", "th:bogus2"]

    assert for(d <- r.diagnostics, d.code == "script_not_analyzed", do: d.detail) ==
             ["th:onclick"]
  end

  test "data-th- attributes are the same as th: ones" do
    key = "templates/fragments/forms.html"
    button = with_attribute(key, "data-th-text", "\#{save}")
    assert %Mark{label: "Save"} = Enum.find(run(key).marks, &(&1.node == button))
  end

  test "options are validated with pointers" do
    assert Dialect.validate_options(@options) == :ok

    assert {:error, errors} =
             Dialect.validate_options(%{
               "prefix" => "../x",
               "messages" => ["ok", "/abs", 3],
               "other" => 1
             })

    assert Enum.map(errors, &elem(&1, 0)) == ["/messages/1", "/messages/2", "/other", "/prefix"]
    assert {:error, [{"/messages", _}]} = Dialect.validate_options(%{"messages" => []})
  end

  test "the plugin lists the dialect" do
    assert SdmapThymeleaf.plugins() == [Dialect]
    assert SdmapSdk.compatible?(Dialect.sdk_version())
  end

  property "the result is the same for any context and on a second run" do
    key = "templates/owners/edge.html"
    expected = run(key)

    check all(
            elements <-
              list_of(constant(SdmapSdk.Element.new("template", "app", key)), max_length: 3)
          ) do
      {[{"thymeleaf", r}], []} =
        SdmapSdk.Dialect.run([{Dialect, @options}], document(key), Context.new(elements, []))

      assert r == expected
      assert %Result{} = r
    end
  end
end
