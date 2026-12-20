# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.ReuseTest do
  use ExUnit.Case, async: true

  alias SdmapTools.Reuse

  @toml """
  # Files without comment syntax.
  version = 1

  [[annotations]]
  path = ["spec/priv/schemas/*.json", "spec/examples/**"]
  precedence = "closest"
  SPDX-FileCopyrightText = "2026 financelurker"
  SPDX-License-Identifier = "Apache-2.0"

  [[annotations]]
  path = "plugins/webmap/priv/vendor/leaflet/**" # third party
  SPDX-FileCopyrightText = ["2010-2023 Volodymyr Agafonkin", "2010-2011 CloudMade"]
  SPDX-License-Identifier = "BSD-2-Clause"
  """

  test "parses annotations" do
    assert {:ok, [schemas, leaflet]} = Reuse.parse(@toml)

    assert schemas == %{
             paths: ["spec/priv/schemas/*.json", "spec/examples/**"],
             license: "Apache-2.0",
             copyright: ["2026 financelurker"]
           }

    assert leaflet.paths == ["plugins/webmap/priv/vendor/leaflet/**"]
    assert leaflet.copyright == ["2010-2023 Volodymyr Agafonkin", "2010-2011 CloudMade"]
  end

  test "matches paths like REUSE globs, the last annotation winning" do
    {:ok, annotations} = Reuse.parse(@toml)
    assert Reuse.license_for(annotations, "spec/priv/schemas/map.schema.json") == "Apache-2.0"
    assert Reuse.license_for(annotations, "spec/priv/schemas/sub/x.json") == nil
    assert Reuse.license_for(annotations, "spec/examples/a/b.json") == "Apache-2.0"

    assert Reuse.license_for(annotations, "plugins/webmap/priv/vendor/leaflet/leaflet.js") ==
             "BSD-2-Clause"

    assert Reuse.license_for(annotations, "core/x.json") == nil

    twice = annotations ++ [%{paths: ["spec/**"], license: "MIT", copyright: ["x"]}]
    assert Reuse.license_for(twice, "spec/examples/a.json") == "MIT"
    assert Reuse.path_matches?("a/\\*.json", "a/*.json")
    refute Reuse.path_matches?("a/\\*.json", "a/b.json")
  end

  test "rejects what it does not support" do
    assert {:error, "missing version = 1" <> _} = Reuse.parse("[[annotations]]\npath = \"a\"\n")
    assert {:error, "line 2: unsupported syntax"} = Reuse.parse("version = 1\n[annotations]\n")
    assert {:error, "line 1: unexpected key" <> _} = Reuse.parse("path = \"x\"\n")

    assert {:error, "annotation 1:" <> _} =
             Reuse.parse(
               ~s(version = 1\n[[annotations]]\npath = "a"\nSPDX-License-Identifier = "MIT"\n)
             )

    assert {:error, "annotation 1:" <> _} =
             Reuse.parse("""
             version = 1
             [[annotations]]
             path = "a"
             precedence = "override"
             SPDX-FileCopyrightText = "x"
             SPDX-License-Identifier = "MIT"
             """)

    assert {:error, "line 4: duplicate key path"} =
             Reuse.parse(~s(version = 1\n[[annotations]]\npath = "a"\npath = "b"\n))
  end

  @tag :tmp_dir
  test "reads REUSE.toml from the root, which may be missing", %{tmp_dir: dir} do
    assert Reuse.read!(dir) == []
    File.write!(Path.join(dir, "REUSE.toml"), @toml)
    assert length(Reuse.read!(dir)) == 2
    File.write!(Path.join(dir, "REUSE.toml"), "nonsense")
    assert_raise Mix.Error, ~r/REUSE.toml: line 1/, fn -> Reuse.read!(dir) end
  end
end
