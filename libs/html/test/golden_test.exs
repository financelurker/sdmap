# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.GoldenTest do
  use ExUnit.Case, async: true

  alias SdmapHtml.{Comment, Doctype, Element, Text}

  @fixtures Path.expand("fixtures", __DIR__)
  @golden Path.expand("golden", __DIR__)

  for fixture <- @fixtures |> File.ls!() |> Enum.sort() do
    @fixture fixture
    test "golden #{fixture}" do
      bytes = File.read!(Path.join(@fixtures, @fixture))
      {:ok, doc} = SdmapHtml.parse(bytes)
      actual = dump(doc)
      golden = Path.join(@golden, Path.rootname(@fixture) <> ".txt")

      if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(golden, actual)

      assert actual == File.read!(golden),
             "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"

      assert {:ok, doc} == SdmapHtml.parse(bytes)
    end
  end

  # A readable dump of the tree: one node per line, indented by depth.
  defp dump(doc) do
    header = "encoding #{doc.encoding} (#{doc.encoding_source}), #{doc.node_count} nodes\n"
    nodes = doc.children |> Enum.map(&node(&1, "")) |> IO.iodata_to_binary()

    diagnostics =
      Enum.map(doc.diagnostics, fn d ->
        "#{d.line}:#{d.column} #{d.code}#{if d.detail, do: " " <> inspect(d.detail)}\n"
      end)

    IO.iodata_to_binary([header, "\n", nodes, "\ndiagnostics\n", diagnostics])
  end

  defp node(%Element{} = e, indent) do
    ns = if e.namespace == :html, do: "", else: " #{e.namespace}"
    sc = if e.self_closing, do: " /", else: ""

    attrs =
      Enum.map(e.attributes, fn a ->
        raw = if a.value_offset, do: " @#{a.value_offset}+#{a.value_length}", else: ""
        ["\n", indent, "    ", a.name, "=", inspect(a.value), " ", pos(a), raw]
      end)

    [
      indent,
      "#{e.id} <#{e.name}>#{ns}#{sc} ",
      pos(e),
      attrs,
      "\n" | Enum.map(e.children, &node(&1, indent <> "  "))
    ]
  end

  defp node(%Text{} = t, indent),
    do: [indent, "#{t.id} text #{inspect(t.text)} ", pos(t), " +#{t.length}\n"]

  defp node(%Comment{} = c, indent),
    do: [indent, "#{c.id} comment #{inspect(c.text)} ", pos(c), "\n"]

  defp node(%Doctype{} = d, indent),
    do: [indent, "#{d.id} doctype #{inspect({d.name, d.public_id, d.system_id})} ", pos(d), "\n"]

  defp pos(n), do: "#{n.line}:#{n.column}@#{n.offset}"
end
