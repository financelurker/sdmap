# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsonTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}

  defp sample do
    artifact =
      Element.new("artifact", "app", "artifact",
        name: "app 1.0",
        attributes: %{"sha256" => String.duplicate("a", 64), "size" => 10}
      )

    package =
      Element.new("namespace", "app", "org.example", parent: artifact.id, layers: ["java"])

    class =
      Element.new("unit", "app", "org.example.Owner",
        name: "Owner",
        parent: package.id,
        layers: ["java"],
        attributes: %{"kind" => "class"}
      )

    elements = [artifact, package, class]

    %SdmapSdk.Output.Input{
      name: "Sample \"app\" </script>",
      sources: [%{id: "app", type: "jar", mode: :pinned, snapshot: String.duplicate("0", 64)}],
      analyzers: [
        %{type: "spring", version: "1.2.0", status: :excluded},
        %{type: "jar", version: "1.0.0", status: :ran}
      ],
      elements: elements,
      links: [Link.new("references", class.id, package.id)]
    }
  end

  defp render(input) do
    {:ok, [{"map.json", content}]} = SdmapJson.render(input, %{})
    IO.iodata_to_binary(content)
  end

  test "writes the map as a valid map document" do
    json = render(sample())
    assert String.ends_with?(json, "}\n")
    document = JSON.decode!(json)
    assert SdmapSpec.validate(:map, document) == :ok
    assert document["name"] == "Sample \"app\" </script>"
    assert document["spec_version"] == SdmapSpec.version()
    assert [%{"mode" => "pinned", "id" => "app"}] = document["sources"]
    assert length(document["elements"]) == 3
    assert [%{"type" => "references"}] = document["links"]

    assert document["analyzers"] == [
             %{"type" => "jar", "version" => "1.0.0", "status" => "ran"},
             %{"type" => "spring", "version" => "1.2.0", "status" => "excluded"}
           ]
  end

  test "writes estimates apart from the facts, only if inferencers are listed" do
    input = sample()
    refute Map.has_key?(JSON.decode!(render(input)), "inferences")

    [_artifact, package, class] = input.elements
    estimate = SdmapSdk.Inference.new("similar", [class.id, package.id], 61, "test", "rules 1")

    with_estimates = %{
      input
      | inferencers: [%{type: "similarity", version: "1.0.0", status: :ran}],
        inferences: [estimate]
    }

    document = JSON.decode!(render(with_estimates))
    assert SdmapSpec.validate(:map, document) == :ok
    assert [%{"type" => "similarity", "status" => "ran"}] = document["inferencers"]
    assert [%{"kind" => "similar", "value" => 61}] = document["inferences"]
    assert Map.drop(document, ["inferencers", "inferences"]) == JSON.decode!(render(input))
  end

  property "the file does not depend on the order of elements and links" do
    input = sample()
    expected = render(input)

    check all(elements <- constant(input.elements) |> map(&Enum.shuffle/1), max_runs: 20) do
      assert render(%{input | elements: elements}) == expected
    end
  end

  test "has no options" do
    assert SdmapJson.validate_options(%{}) == :ok
    assert {:error, [{"/path", _}]} = SdmapJson.validate_options(%{"path" => "x"})
  end
end
