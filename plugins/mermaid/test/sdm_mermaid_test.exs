# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmMermaidTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmSdk.Element

  @golden Path.expand("golden/sample-app/README.md", __DIR__)

  defp input(elements, links, name \\ "Sample app") do
    %SdmSdk.Output.Input{
      name: name,
      sources: [%{id: "app", type: "jar", mode: :pinned, snapshot: String.duplicate("0", 64)}],
      elements: elements,
      links: links
    }
  end

  # The sample app with the default views a core derives for it.
  defp sample do
    {elements, links} = SdmUml.TestHelper.sample_app(:raw)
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
    {:ok, files} = SdmMermaid.render(input, options)
    Enum.map(files, fn {path, content} -> {path, IO.iodata_to_binary(content)} end)
  end

  defp blocks(readme) do
    for [_, text] <- Regex.scan(~r/^```mermaid\n(.*?)^```\n/ms, readme), do: text
  end

  test "matches the golden README for the sample app" do
    {"README.md", actual} = hd(render(sample()))
    if System.get_env("SDM_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)
    assert actual == File.read!(@golden)
  end

  test "writes every diagram of the README as a file of its own" do
    [{"README.md", readme} | files] = render(sample())
    texts = Enum.map(files, &elem(&1, 1))

    %{elements: elements, links: links, views: views} = sample()

    per_view =
      for v <- views do
        {e, l} = SdmUml.view(elements, links, v)
        length(SdmUml.mermaid(SdmUml.diagrams(e, l)))
      end

    assert length(files) == Enum.sum(per_view) + length(SdmUml.sequences(elements, links, 1))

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

    assert {:error, %{code: :unknown_view}} = SdmMermaid.render(sample(), %{"views" => ["ops"]})
    assert SdmMermaid.validate_options(%{"views" => []}) != :ok
    assert SdmMermaid.validate_options(%{"views" => ["code", "code"]}) != :ok
    assert SdmMermaid.validate_options(%{"views" => ["spring"]}) == :ok
  end

  test "without views from the core, draws the code as it is" do
    %{elements: elements, links: links} = sample()
    [{"README.md", readme} | _] = render(input(elements, links))
    refute readme =~ "Services"
    refute readme =~ "## code"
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
    package = Element.new("package", "app", "p", name: nasty, parent: artifact.id)

    class =
      Element.new("class", "app", "p.C",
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

  test "says so when there are no diagrams" do
    [{"README.md", readme}] = render(input([], [], "Empty"))
    assert readme =~ "The map has no diagrams."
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
    assert SdmMermaid.validate_options(%{}) == :ok
    assert SdmMermaid.validate_options(%{"sequence_depth" => 1}) == :ok
    assert SdmMermaid.validate_options(%{"sequence_depth" => 20}) == :ok
    assert {:error, [{"/x", _}]} = SdmMermaid.validate_options(%{"x" => 1})

    for bad <- [0, 21, "2", 1.5, nil] do
      assert {:error, [{"/sequence_depth", "must be an integer from 1 to 20"}]} =
               SdmMermaid.validate_options(%{"sequence_depth" => bad})
    end
  end
end
