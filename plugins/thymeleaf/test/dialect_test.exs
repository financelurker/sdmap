# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmThymeleaf.DialectTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmSdk.Dialect.{Address, Binding, Context, Document, Include, Mark, Result}
  alias SdmThymeleaf.Dialect

  doctest SdmThymeleaf
  doctest SdmThymeleaf.Expressions
  doctest SdmThymeleaf.Messages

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
    {:ok, tree} = SdmHtml.parse(Map.fetch!(files, path))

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

  defp templates do
    for {@root <> key, _} <- files(), String.ends_with?(key, ".html"), do: key
  end

  defp run(key, options \\ @options) do
    {[{"thymeleaf", result}], []} =
      SdmSdk.Dialect.run([{Dialect, options}], document(key), Context.new([], []))

    result
  end

  defp node(key, fun) do
    document(key).tree |> SdmHtml.Tree.nodes() |> Enum.find(fun) |> Map.fetch!(:id)
  end

  defp with_attribute(key, name, value),
    do: node(key, &(is_struct(&1, SdmHtml.Element) and SdmHtml.Tree.attribute(&1, name) == value))

  test "the pet clinic matches the golden file" do
    actual =
      Enum.map_join(Enum.sort(templates()), fn key ->
        "# #{key}\n" <> inspect(run(key), pretty: true, limit: :infinity) <> "\n"
      end)

    if System.get_env("SDM_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDM_UPDATE_GOLDEN=1 to update it and review the diff"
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
      form = node(key, &(is_struct(&1, SdmHtml.Element) and &1.name == "form" and &1.id > 0))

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
        SdmSdk.Dialect.run([{Dialect, @options}], document(key, files), Context.new([], []))

      ids =
        for e <- SdmHtml.Tree.nodes(document(key, files).tree),
            is_struct(e, SdmHtml.Element),
            id = SdmHtml.Tree.attribute(e, "id"),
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
      assert Dialect.self_closing?("templates/owners/x.html", %{})
      refute Dialect.self_closing?("static/x.html", %{})
      assert Dialect.self_closing?("views/x.htm", %{"prefix" => "views/", "suffix" => ".htm"})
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
        SdmSdk.Dialect.run([{Dialect, @options}], document(key, files), Context.new([], []))

      tree = document(key, files).tree
      marks = Map.new(result.marks, &{&1.node, &1})

      id = fn value ->
        tree
        |> SdmHtml.Tree.nodes()
        |> Enum.find(
          &(is_struct(&1, SdmHtml.Element) and SdmHtml.Tree.attribute(&1, "id") == value)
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
    assert SdmThymeleaf.plugins() == [Dialect]
    assert SdmSdk.compatible?(Dialect.sdk_version())
  end

  property "the result is the same for any context and on a second run" do
    key = "templates/owners/edge.html"
    expected = run(key)

    check all(
            elements <-
              list_of(constant(SdmSdk.Element.new("template", "app", key)), max_length: 3)
          ) do
      {[{"thymeleaf", r}], []} =
        SdmSdk.Dialect.run([{Dialect, @options}], document(key), Context.new(elements, []))

      assert r == expected
      assert %Result{} = r
    end
  end
end
