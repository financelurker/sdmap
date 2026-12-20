# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.MermaidTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapUml.TestHelper

  alias SdmapUml.Mermaid

  doctest SdmapUml.Mermaid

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
    actual = elements |> SdmapUml.diagrams(links) |> SdmapUml.mermaid() |> markdown()

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "has a diagram for every node with children and for members shown only in flowcharts" do
    {elements, links} = sample_app()
    diagrams = elements |> SdmapUml.diagrams(links) |> SdmapUml.mermaid()
    paths = Enum.map(diagrams, &{Enum.join(&1.path, " / "), &1.type})

    assert {"sample-app 0.1.0", :flowchart} in paths
    assert {"sample-app 0.1.0 / HTTP API", :class_diagram} in paths
    assert {"sample-app 0.1.0 / Code", :flowchart} in paths
    assert {"sample-app 0.1.0 / Code / io.sdmap.sample / owner", :class_diagram} in paths
    assert {"sample-app 0.1.0 / Database", :class_diagram} in paths
    refute Enum.any?(paths, fn {path, _} -> String.ends_with?(path, "OwnerService") end)
  end

  test "names the section of each member of an interface with sections" do
    orders = %SdmapUml.Member{name: "orders", element: "o", stereotypes: ["kafka"]}

    api = %SdmapUml.Node{
      id: "api",
      kind: :interface,
      name: "Emitted events",
      stereotypes: ["interface"],
      sections: [{"publish", [orders]}, {"listen", [orders]}]
    }

    text = Mermaid.diagram(%SdmapUml.Node{id: "c", kind: :package, name: "c", children: [api]})

    assert text =~ "«kafka» orders #123;publish#125;"
    assert text =~ "«kafka» orders #123;listen#125;"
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
    ~r/\A  n\d+ (-->|-\.->)(\|"#{@text}+"\|)? n\d+\z/u,
    ~r/\A  i\d+\(\("(provides|requires) #{@text}+"\)\) --- n\d+\z/u
  ]

  property "writes only well-formed lines, whatever the names in the map" do
    check all({elements, links} <- hostile_map(), max_runs: 50) do
      for d <- elements |> SdmapUml.diagrams(links) |> SdmapUml.mermaid() do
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
      expected = elements |> SdmapUml.diagrams(links) |> SdmapUml.mermaid()
      :rand.seed(:exsss, seed)

      assert elements
             |> Enum.shuffle()
             |> SdmapUml.diagrams(Enum.shuffle(links))
             |> SdmapUml.mermaid() == expected
    end
  end

  defp decode(text) do
    Regex.replace(~r/#(\d+);/, text, fn _, code -> <<String.to_integer(code)::utf8>> end)
  end
end
