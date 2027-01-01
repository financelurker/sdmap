# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.HttpTest do
  use ExUnit.Case, async: true

  import SdmapJavaIo.TestHelper

  alias SdmapJavaIo.{External, Http}

  setup_all do
    input = input(%{}, :http)
    assert Http.applies?(input)
    refute Http.applies?(input())
    {:ok, c} = Http.analyze(input)
    %{input: input, c: c, keys: Map.new(input.elements ++ c.elements, &{&1.id, short(&1.key)})}
  end

  defp short("io.sdmap.clients.JdkRequests#" <> key), do: key |> String.split("(") |> hd()
  defp short(key), do: key

  test "a request has the URL and the method of the calls that build it", %{c: c, keys: keys} do
    assert Enum.sort(for l <- c.links, do: {keys[l.from], keys[l.to], l.attributes["runs"]}) == [
             {"either", "http jdk DELETE /either", "possible"},
             {"either", "http jdk PATCH /either", "possible"},
             {"later", "http jdk GET /later", nil},
             {"put", "http jdk PUT /put", nil},
             {"send", "http orders POST /v1/send", nil},
             {"stream", "http - GET /stream", nil},
             {"written", "http jdk POST /written", nil}
           ]
  end

  test "only a request that nobody waits for is asynchronous", %{c: c, keys: keys} do
    assert ["later"] =
             for(%{attributes: %{"synchronous" => false}} = l <- c.links, do: keys[l.from])
  end

  test "a connection makes its request once, at the first call that asks for the answer",
       context do
    [put] = for l <- context.c.links, context.keys[l.from] == "put", do: l
    [method] = for e <- context.input.elements, e.id == put.from, do: e
    [node] = put.attributes["nodes"]

    assert Enum.at(method.attributes["control_flow"]["nodes"], node)["method"] =~
             "#getResponseCode("
  end

  test "the calls of a known request are not noted as unknown", %{input: input, c: c, keys: keys} do
    {:ok, notes} = External.analyze(%{input | links: input.links ++ c.links})
    noted = for e <- notes.enrichments, do: keys[e.element]

    assert Enum.filter(noted, &(&1 in Map.values(keys) and &1 =~ ~r/^\w+$/)) == [
             "file",
             "unknown"
           ]
  end

  test "a setting that names the URL is named with the operation", %{c: c} do
    assert [%{"key" => "orders.url", "part" => "address", "profile" => "default"}] =
             Enum.find(c.elements, &(&1.name == "POST /v1/send")).attributes["resolved_from"]
  end

  test "a request that comes from outside is a warning, a file is none", %{c: c} do
    assert [%{code: :unresolved_url, message: message}] = c.diagnostics
    assert message =~ "JdkRequests#unknown"
  end

  test "an operation that another analyzer found is linked, not added again", context do
    known = Enum.find(context.c.elements, &(&1.name == "PUT /put"))
    input = %{context.input | elements: [known | context.input.elements]}
    {:ok, again} = Http.analyze(input)
    assert length(again.elements) == length(context.c.elements) - 1
    assert again.links == context.c.links
  end

  test "a class that requests may have a method without code", %{input: input, c: c} do
    elements =
      Enum.map(input.elements, fn e ->
        if e.key =~ "JdkRequests#<init>",
          do: %{e | attributes: Map.delete(e.attributes, "control_flow")},
          else: e
      end)

    assert elements != input.elements
    assert {:ok, ^c} = Http.analyze(%{input | elements: elements})
  end

  test "options are refused" do
    assert Http.validate_options(%{}) == :ok

    assert Http.validate_options(%{"a" => 1}) ==
             {:error, [{"/a", "is not an option of the java_http analyzer"}]}
  end
end
