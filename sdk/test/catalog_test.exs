# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.CatalogTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Catalog

  doctest Catalog

  test "an entry is open until its stage is reached, or for good if it is only reported" do
    entries =
      for {name, decision, stage} <- [
            {"a", "evaluate", 2},
            {"b", "evaluate", 3},
            {"c", "report", 1},
            {"d", "none", 3},
            {"e", "type", 3},
            {"f", "display", 3}
          ],
          do: "area\t#{name}\tkind\t#{decision}\t#{stage}\tmeaning\tnote"

    text = Enum.join(["# A comment", "# stage: 2" | entries], "\n")
    assert for(%{open: true} = e <- Catalog.parse(text), do: e.name) == ["b", "c"]
  end
end
