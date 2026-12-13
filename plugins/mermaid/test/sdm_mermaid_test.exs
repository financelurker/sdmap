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
      links: links,
      visibility_levels: ["public"]
    }
  end

  defp sample do
    {elements, links} = SdmUml.TestHelper.sample_app()
    input(elements, links)
  end

  defp render(input) do
    {:ok, files} = SdmMermaid.render(input, %{})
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

    assert length(files) ==
             length(SdmUml.mermaid(SdmUml.diagrams(sample().elements, sample().links)))

    assert Enum.sort(blocks(readme)) == Enum.sort(texts)
    assert Enum.map(files, &elem(&1, 0)) == Enum.sort(Enum.map(files, &elem(&1, 0)))

    for {path, _} <- files do
      assert path =~ ~r"\Adiagrams/([a-z0-9]+(-[a-z0-9]+)*-)?[0-9a-f]{12}\.mmd\z"
      assert readme =~ "](#{path})"
    end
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

  test "has no options" do
    assert SdmMermaid.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = SdmMermaid.validate_options(%{"x" => 1})
  end
end
