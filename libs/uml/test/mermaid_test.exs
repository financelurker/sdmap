# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.MermaidTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmUml.TestHelper

  alias SdmSdk.Link
  alias SdmUml.Mermaid

  doctest SdmUml.Mermaid

  @golden Path.expand("golden/sample-app.md", __DIR__)

  # All diagrams of the sample app as Markdown, so that the golden file can
  # be read (and its diagrams seen) on GitHub.
  defp markdown(diagrams) do
    header = """
    <!--
    SPDX-FileCopyrightText: 2026 financelurker
    SPDX-License-Identifier: AGPL-3.0-only
    -->

    # Sample app: UML diagrams

    Golden file of `libs/uml/test/mermaid_test.exs`.
    """

    Enum.map_join([header | Enum.map(diagrams, &section/1)], "\n", & &1)
  end

  defp section(d) do
    "## #{Enum.join(d.path, " / ")}\n\n```mermaid\n#{d.text}```\n"
  end

  test "matches the golden file for the sample app" do
    {elements, links} = sample_app()
    actual = elements |> SdmUml.diagrams(links) |> SdmUml.mermaid() |> markdown()

    if System.get_env("SDM_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDM_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "has a diagram for every node with children and for members shown only in flowcharts" do
    {elements, links} = sample_app()
    diagrams = elements |> SdmUml.diagrams(links) |> SdmUml.mermaid()
    paths = Enum.map(diagrams, &{Enum.join(&1.path, " / "), &1.type})

    assert {"sample-app 0.1.0", :flowchart} in paths
    assert {"sample-app 0.1.0 / HTTP API", :class_diagram} in paths
    assert {"sample-app 0.1.0 / Code", :flowchart} in paths
    assert {"sample-app 0.1.0 / Code / org.sdm.sample.owner", :class_diagram} in paths
    assert {"sample-app 0.1.0 / Database", :class_diagram} in paths
    refute Enum.any?(paths, fn {path, _} -> String.ends_with?(path, "OwnerService") end)
  end

  describe "escape/1" do
    property "keeps only harmless characters and entity codes, and can be decoded" do
      check all(text <- StreamData.string(:printable, max_length: 40)) do
        escaped = Mermaid.escape(text)
        assert escaped =~ ~r/\A(?:[A-Za-z0-9 _.,:=\/@'\-«»]|#\d+;)*\z/u
        assert decode(escaped) == String.replace(text, ~r/[\x00-\x1F\x7F]/, " ")
      end
    end

    test "turns control characters into spaces and invalid UTF-8 into the replacement character" do
      assert Mermaid.escape("a\nb\tc\u007F") == "a b c "
      assert Mermaid.escape(<<?a, 0xFF, ?b>>) == "a#65533;b"
    end
  end

  # Every line a diagram can have. Anything from the map is inside a label
  # or member and consists of harmless characters and entity codes only.
  @text "(?:[A-Za-z0-9 _.,:=/@'\\-«»]|#\\d+;)"
  @class_lines [
    ~r/\AclassDiagram\z/u,
    ~r/\A  class n\d+\["#{@text}+"\]( \{)?\z/u,
    ~r/\A    <<#{@text}+>>\z/u,
    ~r/\A    [+\-#~]?#{@text}*(\(#{@text}*\)#{@text}*)?\$?\z/u,
    ~r/\A  \}\z/u,
    ~r/\A  n\d+ (--\|>|\.\.\|>|\.\.>|-->) n\d+( : #{@text}+)?\z/u
  ]
  @flow_lines [
    ~r/\A%% Mermaid has no component or package diagrams: approximated as a flowchart\.\z/u,
    ~r/\Aflowchart TB\z/u,
    ~r/\A {2,4}n\d+\["#{@text}+(<br\/>#{@text}*)?"\]\z/u,
    ~r/\A  subgraph n\d+\["#{@text}+(<br\/>#{@text}*)?"\]\z/u,
    ~r/\A  end\z/u,
    ~r/\A  n\d+ (-->|-\.->)(\|"#{@text}+"\|)? n\d+\z/u
  ]

  property "writes only well-formed lines, whatever the names in the map" do
    check all({elements, links} <- hostile_map(), max_runs: 50) do
      for d <- elements |> SdmUml.diagrams(links) |> SdmUml.mermaid() do
        patterns = if d.type == :class_diagram, do: @class_lines, else: @flow_lines
        assert String.ends_with?(d.text, "\n")

        for line <- String.split(d.text, "\n", trim: true) do
          assert Enum.any?(patterns, &Regex.match?(&1, line)),
                 "unexpected line #{inspect(line)} in\n#{d.text}"
        end

        defined =
          Regex.scan(~r/(?:class|subgraph|^ +) ?(n\d+)\[/m, d.text) |> Enum.map(&List.last/1)

        used = Regex.scan(~r/\b(n\d+)\b/, d.text) |> Enum.map(&List.last/1)
        assert MapSet.subset?(MapSet.new(used), MapSet.new(defined))
      end
    end
  end

  property "does not depend on the order of elements and links" do
    check all({elements, links} <- hostile_map(), seed <- StreamData.integer(), max_runs: 25) do
      expected = elements |> SdmUml.diagrams(links) |> SdmUml.mermaid()
      :rand.seed(:exsss, seed)

      assert elements
             |> Enum.shuffle()
             |> SdmUml.diagrams(Enum.shuffle(links))
             |> SdmUml.mermaid() == expected
    end
  end

  # A random map with names made of characters that mean something to
  # Mermaid, Markdown or HTML.
  defp hostile_map do
    name =
      StreamData.string(
        Enum.concat([~c"aZ09 _.$#%{}()[]<>\"'`|;:*~+-=/\\\n", [?ä, ?«, ?», 0x1F600]]),
        min_length: 1,
        max_length: 12
      )

    gen all(
          names <- StreamData.uniq_list_of(name, min_length: 8, max_length: 20),
          picks <-
            StreamData.list_of(
              StreamData.tuple({StreamData.integer(0..100), StreamData.integer(0..100)}),
              max_length: 20
            )
        ) do
      build_map(names, picks)
    end
  end

  defp build_map(names, picks) do
    [n1, n2, n3, n4, n5, n6, n7, n8 | more] = names
    artifact = element("artifact", "app.jar", name: n1)
    package = element("package", "p", name: n2, parent: artifact.id)

    class =
      element("class", "p.C",
        name: n3,
        parent: package.id,
        attributes: %{
          "kind" => "class",
          "access" => ["public", "abstract"],
          "fields" => [%{"name" => n4, "type" => n5, "access" => ["private", "static"]}],
          "s" => %{"stereotypes" => [n6]}
        }
      )

    inner =
      element("class", "p.C$I", name: n7, parent: class.id, attributes: %{"kind" => "interface"})

    method =
      element("method", "p.C#m(int)",
        name: "m",
        parent: class.id,
        attributes: %{
          "parameters" => [n8],
          "returns" => n5,
          "access" => ["protected"],
          "s" => %{"roles" => [n4]}
        }
      )

    extra =
      for {text, i} <- Enum.with_index(more) do
        case rem(i, 5) do
          0 ->
            element("http_endpoint", "GET " <> text,
              name: text,
              parent: artifact.id,
              attributes: %{"produces" => [text]}
            )

          1 ->
            element("config_property", text,
              parent: artifact.id,
              attributes: %{"profiles" => [text]}
            )

          2 ->
            element("db_table", "s.sql#" <> text,
              name: text,
              parent: artifact.id,
              attributes: %{
                "columns" => [%{"name" => text, "type" => text}],
                "primary_key" => [text]
              }
            )

          3 ->
            element("resource_file", "x/" <> text <> "/y", parent: artifact.id)

          4 ->
            element(text, text, parent: artifact.id)
        end
      end

    elements = [artifact, package, class, inner, method | extra]
    ids = Enum.map(elements, & &1.id)
    types = ["calls", "exposes", "references", "renders", Enum.at(names, 3)]

    links =
      for {a, b} <- picks,
          from = Enum.at(ids, rem(a, length(ids))),
          to = Enum.at(ids, rem(b, length(ids))),
          from != to do
        Link.new(Enum.at(types, rem(a + b, length(types))), from, to, %{
          "heuristic" => rem(a, 2) == 0
        })
      end
      |> Enum.uniq_by(&{&1.from, &1.type, &1.to})

    {elements, links}
  end

  defp decode(text) do
    Regex.replace(~r/#(\d+);/, text, fn _, code -> <<String.to_integer(code)::utf8>> end)
  end
end
