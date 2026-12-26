# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.DialectTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Diagnostic, Dialect, Element, Enrichment}

  alias SdmapSdk.Dialect.{
    Address,
    Binding,
    Context,
    Document,
    Fragment,
    Include,
    Mark,
    Offer,
    Result,
    UiDiagnostic
  }

  # A tree as a test base analyzer defines it: a list of nodes
  # `{ref, attributes}`, where `ref` is the node's index path.
  defmodule Thymeleaf do
    @moduledoc false
    @behaviour SdmapSdk.Dialect

    def type, do: "thymeleaf"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: ["th:", "data-th-"]
    def validate_options(_), do: :ok

    def self_closing?(key, context),
      do: String.starts_with?(key, context.options["prefix"] || "t/")

    def analyze(doc, context) do
      offers =
        for {ref, attrs} <- doc.tree,
            action = attrs["th:action"],
            do: %Offer{node: ref, technology: "web", address: "POST " <> action}

      addresses =
        for {ref, attrs} <- doc.tree,
            action = attrs["th:action"],
            do: %Address{
              node: ref,
              technology: "http",
              address: "POST " <> action,
              mode: :replaces
            }

      bindings =
        for {ref, attrs} <- doc.tree,
            field = attrs["th:field"],
            do: %Binding{node: ref, kind: "field", name: field, expression: "*{" <> field <> "}"}

      marks =
        for {ref, attrs} <- doc.tree,
            Map.has_key?(attrs, "th:if"),
            do: %Mark{node: ref, conditional: true}

      unknown =
        for {ref, attrs} <- doc.tree,
            {name, _} <- attrs,
            name == "th:bogus",
            do: %UiDiagnostic{node: ref, code: "unknown_dialect_attribute", detail: name}

      enrichments =
        for e <- context.elements,
            e.type == "template",
            do:
              Enrichment.new(e.id, attributes: %{"thymeleaf" => %{"options" => context.options}})

      {:ok,
       %Result{
         offers: Enum.reverse(offers),
         addresses: addresses,
         bindings: Enum.reverse(bindings),
         marks: marks,
         diagnostics: unknown,
         enrichments: enrichments
       }}
    end
  end

  defmodule Htmx do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "htmx"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: ["hx-", "data-hx-"]
    def validate_options(_), do: :ok

    def analyze(doc, _),
      do:
        {:ok,
         %Result{
           addresses:
             for(
               {ref, attrs} <- doc.tree,
               post = attrs["hx-post"],
               do: %Address{node: ref, technology: "http", address: "POST " <> post}
             )
         }}
  end

  defmodule Integration do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "thymeleaf_spring"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: []
    def validate_options(_), do: :ok
    def applies?(context), do: Enum.any?(context.elements, &(&1.type == "operation"))
    def analyze(_, _), do: {:ok, %Result{warnings: [Diagnostic.warning(:x, "seen")]}}
  end

  defmodule Clash do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "another"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: ["th:x-", "Bad", "ok-"]
    def validate_options(_), do: :ok
    def analyze(_, _), do: {:error, Diagnostic.error(:broken, "cannot")}
  end

  defmodule Raising do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "raising"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: []
    def validate_options(_), do: :ok
    def analyze(_, _), do: raise("boom")
  end

  defmodule Invalid do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "invalid"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: []
    def validate_options(_), do: :ok
    def analyze(_, _), do: :ok
  end

  defmodule BadApplies do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "bad_applies"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: []
    def validate_options(_), do: :ok
    def applies?(_), do: throw(:nope)
    def analyze(_, _), do: {:ok, %Result{}}
  end

  defmodule Vue do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "vue"
    def sdk_version, do: "0.1.0"
    def language, do: "js"
    def prefixes, do: ["v-"]
    def validate_options(_), do: :ok
    def analyze(_, _), do: raise("never runs on html")
  end

  defmodule Expanding do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "expanding"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: []
    def validate_options(_), do: :ok
    def analyze(_, _), do: {:ok, %Result{}}

    def expand(doc, context) do
      tree = doc.tree ++ [{[9], %{"added" => context.options["tag"]}}]
      {:ok, tree, [%UiDiagnostic{node: [9], code: "limit_exceeded"}]}
    end
  end

  defmodule BadExpand do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "bad_expand"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: []
    def validate_options(_), do: :ok
    def analyze(_, _), do: {:ok, %Result{}}
    def expand(_, _), do: raise("broken")
  end

  # Tells the test process each time it prepares.
  defmodule Preparing do
    @moduledoc false
    @behaviour SdmapSdk.Dialect
    def type, do: "preparing"
    def sdk_version, do: "0.1.0"
    def language, do: "html"
    def prefixes, do: []
    def validate_options(_), do: :ok

    def prepare(context) do
      send(self(), :prepared)
      if context.options["broken"], do: raise("broken")
      {context.options["tag"], length(context.elements)}
    end

    def self_closing?(_key, context), do: context.prepared == {"x", 3}

    def analyze(_doc, context) do
      {tag, n} = context.prepared
      {:ok, %Result{marks: [%Mark{node: [n], kind: tag}]}}
    end

    def expand(doc, context),
      do: {:ok, [{[0], %{"tag" => elem(context.prepared, 0)}} | doc.tree], []}
  end

  defp document do
    %Document{
      language: "html",
      source: "app",
      item: "artifact",
      path: "templates/owners/edit.html",
      tree: [
        {[0], %{"th:action" => "/owners/{}/edit"}},
        {[0, 1], %{"th:field" => "lastName", "th:if" => "${x}"}},
        {[0, 2], %{"hx-post" => "/owners/{}/check", "th:bogus" => ""}},
        {[0, 3], %{"th:field" => "firstName"}}
      ]
    }
  end

  defp context do
    artifact = Element.new("artifact", "app", "petclinic.jar")
    template = Element.new("template", "app", "templates/owners/edit.html", parent: artifact.id)

    operation =
      Element.new("operation", "app", "http - POST /owners/{}/edit", parent: artifact.id)

    Context.new([artifact, template, operation], [])
  end

  describe "order/1" do
    test "orders dialects by type and leaves out repeats" do
      entries = [{Thymeleaf, %{}}, {Htmx, %{}}, {Integration, %{}}, {Htmx, %{}}]
      {ordered, warnings} = Dialect.order(entries)

      assert Enum.map(ordered, fn {m, _} -> m.type() end) == [
               "htmx",
               "thymeleaf",
               "thymeleaf_spring"
             ]

      assert warnings == []
    end

    test "reports invalid prefixes and prefixes that overlap" do
      {_, warnings} = Dialect.order([{Thymeleaf, %{}}, {Clash, %{}}])

      assert Enum.map(warnings, &{&1.code, &1.location}) == [
               {:invalid_dialect_prefix, %{"dialect" => "another", "prefix" => "Bad"}},
               {:dialect_prefix_conflict,
                %{"dialects" => "another thymeleaf", "prefixes" => "th: th:x-"}}
             ]

      assert Enum.all?(warnings, &(&1.severity == :warning))
    end

    property "the order does not depend on the input order" do
      entries = [{Thymeleaf, %{}}, {Htmx, %{}}, {Integration, %{}}, {Clash, %{}}, {Vue, %{}}]
      expected = Dialect.order(entries)
      check(all(shuffled <- shuffled(entries)), do: assert(Dialect.order(shuffled) == expected))
    end
  end

  describe "owner/2" do
    test "names the dialect whose prefix an attribute has" do
      entries = [{Thymeleaf, %{}}, {Htmx, %{}}, {Integration, %{}}, {Clash, %{}}]
      assert Dialect.owner(entries, "th:action") == "thymeleaf"
      assert Dialect.owner(entries, "DATA-TH-text") == "thymeleaf"
      assert Dialect.owner(entries, "hx-post") == "htmx"
      assert Dialect.owner(entries, "th:x-y") == "another"
      assert Dialect.owner(entries, "onclick") == nil
      assert Dialect.owner(entries, "bad") == nil
    end
  end

  describe "run/3" do
    test "runs the dialects of the document's language that apply, in order, with their own options" do
      entries = [{Thymeleaf, %{"a" => 1}}, {Htmx, %{}}, {Integration, %{}}, {Vue, %{}}]
      {results, warnings} = Dialect.run(entries, document(), context())

      assert warnings == []
      assert Enum.map(results, &elem(&1, 0)) == ["htmx", "thymeleaf", "thymeleaf_spring"]

      thymeleaf = results |> List.keyfind("thymeleaf", 0) |> elem(1)
      assert [%Offer{node: [0], address: "POST /owners/{}/edit"}] = thymeleaf.offers
      assert [%Address{mode: :replaces}] = thymeleaf.addresses
      assert Enum.map(thymeleaf.bindings, & &1.name) == ["lastName", "firstName"]
      assert [%Mark{node: [0, 1], conditional: true}] = thymeleaf.marks
      assert [%UiDiagnostic{code: "unknown_dialect_attribute"}] = thymeleaf.diagnostics

      assert [%Enrichment{attributes: %{"thymeleaf" => %{"options" => %{"a" => 1}}}}] =
               thymeleaf.enrichments

      htmx = results |> List.keyfind("htmx", 0) |> elem(1)
      assert [%Address{node: [0, 2], mode: :adds}] = htmx.addresses
    end

    test "skips a dialect that does not apply" do
      context = Context.new([], [])
      {results, []} = Dialect.run([{Integration, %{}}, {Htmx, %{}}], document(), context)
      assert Enum.map(results, &elem(&1, 0)) == ["htmx"]
    end

    test "isolates dialects that fail, raise or return something else" do
      entries = [{Clash, %{}}, {Raising, %{}}, {Invalid, %{}}, {Htmx, %{}}, {BadApplies, %{}}]
      {results, warnings} = Dialect.run(entries, document(), context())

      assert Enum.map(results, &elem(&1, 0)) == ["htmx"]
      assert Enum.all?(warnings, &(&1.code == :dialect_failed))

      assert Enum.map(warnings, & &1.location["dialect"]) ==
               ["another", "bad_applies", "invalid", "raising"]

      assert hd(warnings).location["path"] == "templates/owners/edit.html"
      refute Enum.any?(warnings, &String.contains?(&1.message, "boom"))
    end

    property "permuted dialects and document nodes give the same results" do
      entries = [{Thymeleaf, %{}}, {Htmx, %{}}, {Integration, %{}}, {Raising, %{}}]
      doc = document()
      expected = Dialect.run(entries, doc, context())

      check all(
              e <- shuffled(entries),
              nodes <- shuffled(doc.tree)
            ) do
        assert Dialect.run(e, %{doc | tree: nodes}, context()) == expected
      end
    end
  end

  test "self_closing?/4 asks the dialects of the language that apply" do
    c = context()
    assert Dialect.self_closing?([{Htmx, %{}}, {Thymeleaf, %{}}], "html", "t/a.html", c)
    refute Dialect.self_closing?([{Thymeleaf, %{}}], "html", "static/a.html", c)
    assert Dialect.self_closing?([{Thymeleaf, %{"prefix" => "v/"}}], "html", "v/a.html", c)
    refute Dialect.self_closing?([{Thymeleaf, %{}}], "js", "t/a.html", c)
    refute Dialect.self_closing?([{Htmx, %{}}, {BadApplies, %{}}], "html", "t/a.html", c)
  end

  test "expand/3 lets dialects that expand rebuild the tree in their order" do
    entries = [{Htmx, %{}}, {BadExpand, %{}}, {Expanding, %{"tag" => "x"}}, {Vue, %{}}]
    {doc, found, warnings} = Dialect.expand(entries, document(), context())

    assert doc.tree == document().tree ++ [{[9], %{"added" => "x"}}]
    assert found == [{"expanding", [%UiDiagnostic{node: [9], code: "limit_exceeded"}]}]
    assert [%Diagnostic{code: :dialect_failed}] = warnings
    assert Dialect.expand([{Htmx, %{}}], document(), context()) == {document(), [], []}
  end

  describe "prepare/2" do
    test "lets a dialect prepare once for all documents, with the same results as without" do
      entries = [{Thymeleaf, %{}}, {Preparing, %{"tag" => "x"}}, {BadApplies, %{}}, {Vue, %{}}]

      calls = fn c ->
        {Dialect.self_closing?(entries, "html", "a.html", c),
         Dialect.expand(entries, document(), c), Dialect.run(entries, document(), c)}
      end

      unprepared = calls.(context())
      for _ <- 1..3, do: assert_received(:prepared)

      prepared = Dialect.prepare(entries, context())
      assert_received :prepared
      for _ <- 1..3, do: assert(calls.(prepared) == unprepared)
      refute_received :prepared
    end

    test "does not let a dialect prepare that does not apply" do
      assert Dialect.prepare([{Integration, %{}}], Context.new([], [])).dialects ==
               %{{Integration, %{}} => {:ok, nil}}
    end

    test "reports a dialect that fails to prepare for each document and runs the others" do
      entries = [{Preparing, %{"broken" => true}}, {Htmx, %{}}]
      context = Dialect.prepare(entries, context())

      for _ <- 1..2 do
        assert {[{"htmx", _}], [%Diagnostic{code: :dialect_failed, location: location}]} =
                 Dialect.run(entries, document(), context)

        assert location["dialect"] == "preparing"
      end

      assert {_, [], [%Diagnostic{code: :dialect_failed}]} =
               Dialect.expand(entries, document(), context)

      refute Dialect.self_closing?(entries, "html", "a.html", context)
    end
  end

  test "Result.sort/1 removes repeats and sorts every list" do
    o1 = %Offer{node: [1], technology: "web", address: "GET /"}
    o2 = %Offer{node: [0], technology: "web", address: "GET /b"}
    w = Diagnostic.warning(:x, "m", %{"a" => "1"})
    sorted = Result.sort(%Result{offers: [o1, o2, o1], warnings: [w, w]})
    assert sorted.offers == [o2, o1]
    assert sorted.warnings == [w]
  end

  test "Result.sort/1 sorts fragments and includes and keeps fragment_document a boolean" do
    f1 = %Fragment{node: 4, name: "nav"}
    f2 = %Fragment{node: 1, name: "layout"}
    i1 = %Include{node: 9, document: "templates/a.html", fragment: "x"}
    i2 = %Include{node: 2, document: "templates/b.html", fragment: "y", mode: :insert}

    sorted =
      Result.sort(%Result{fragments: [f1, f2, f1], includes: [i1, i2], fragment_document: nil})

    assert sorted.fragments == [f2, f1]
    assert sorted.includes == [i2, i1]
    assert sorted.fragment_document == false
    assert Result.sort(%Result{fragment_document: true}).fragment_document
  end

  defp shuffled(list) do
    list
    |> Enum.map(fn x -> tuple({integer(), constant(x)}) end)
    |> fixed_list()
    |> map(fn pairs -> pairs |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)) end)
  end
end
