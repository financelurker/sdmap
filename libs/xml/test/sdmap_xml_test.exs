# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapXmlTest do
  use ExUnit.Case, async: true

  doctest SdmapXml

  test "refuses entity declarations and never loads external DTDs" do
    assert {:error, :entity_declaration} = SdmapXml.parse(~s(<!DOCTYPE a [<!ELEMENT a ANY>]><a/>))

    assert {:error, :entity_declaration} =
             SdmapXml.parse(~s(<!DOCTYPE beans [<!ENTITY a "aaaa">]><beans>&a;</beans>))

    external =
      ~s(<!DOCTYPE web-app PUBLIC "-//Sun Microsystems, Inc.//DTD Web Application 2.3//EN" ) <>
        ~s("http://java.sun.com/dtd/web-app_2_3.dtd"><web-app><x>1</x></web-app>)

    assert {:ok, %{name: "web-app", children: [%{name: "x", text: "1"}]}} =
             SdmapXml.parse(external)
  end

  test "limits depth and reports malformed documents" do
    deep = String.duplicate("<a>", 100) <> String.duplicate("</a>", 100)
    assert {:error, :too_deep} = SdmapXml.parse(deep)
    assert {:error, :malformed} = SdmapXml.parse("<a><b></a>")
    assert {:error, :malformed} = SdmapXml.parse("")
  end

  test "keeps local names with their namespace and finds children" do
    {:ok, root} =
      SdmapXml.parse(~s(<m:a xmlns:m="urn:x"><m:b>1</m:b><c/><m:b>2</m:b></m:a>))

    assert {root.name, root.ns} == {"a", "urn:x"}
    assert Enum.map(SdmapXml.children(root, "b"), & &1.text) == ["1", "2"]
    assert SdmapXml.child_text(root, "b") == "1"
    assert SdmapXml.child_text(root, "d") == nil
  end
end
