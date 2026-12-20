# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.SpdxTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapTools.Spdx

  defp header(id), do: "# SPDX-FileCopyrightText: 2026 x\n# SPDX-License-Identifier: #{id}\n"

  describe "declared_license/1" do
    test "reads the identifier from a comment or an HTML comment" do
      assert Spdx.declared_license(header("MIT") <> "code") == "MIT"

      assert Spdx.declared_license("<!--\nSPDX-License-Identifier: CC-BY-4.0\n-->\n") ==
               "CC-BY-4.0"
    end

    test "reads an identifier with an exception" do
      assert Spdx.declared_license(header("AGPL-3.0-only WITH AdditionRef-X")) ==
               "AGPL-3.0-only WITH AdditionRef-X"
    end

    test "ignores identifiers after the first 10 lines" do
      content = String.duplicate("\n", 10) <> header("MIT")
      assert Spdx.declared_license(content) == nil
    end
  end

  describe "check_files/1" do
    test "accepts the license of each folder" do
      files = [
        {"core/lib/a.ex", header("AGPL-3.0-only")},
        {"sdk/lib/a.ex", header("Apache-2.0")},
        {"agents/README.md", "<!--\nSPDX-License-Identifier: Apache-2.0\n-->"},
        {"spec/lib/a.ex", header("Apache-2.0")},
        {"spec/README.md", "<!--\nSPDX-License-Identifier: CC-BY-4.0\n-->"},
        {"plugins/git/lib/a.ex", header("AGPL-3.0-only")},
        {"README.md", "<!--\nSPDX-License-Identifier: AGPL-3.0-only\n-->"}
      ]

      assert Spdx.check_files(files) == []
    end

    test "expects the output exception on the files the web map copies into outputs, and nowhere else" do
      exception = "AGPL-3.0-only WITH AdditionRef-SDMap-output-exception"

      files = [
        {"plugins/webmap/priv/app/uml.js", "// SPDX-License-Identifier: #{exception}\n"},
        {"plugins/webmap/priv/app/map.css", "/* SPDX-License-Identifier: AGPL-3.0-only */\n"},
        {"plugins/webmap/lib/a.ex", header(exception)},
        {"core/lib/a.ex", header(exception)}
      ]

      assert Spdx.check_files(files) == [
               {"core/lib/a.ex", {:mismatch, exception, "AGPL-3.0-only"}},
               {"plugins/webmap/lib/a.ex", {:mismatch, exception, "AGPL-3.0-only"}},
               {"plugins/webmap/priv/app/map.css", {:mismatch, "AGPL-3.0-only", exception}}
             ]
    end

    test "reports missing and wrong headers" do
      files = [
        {"sdk/lib/a.ex", header("AGPL-3.0-only")},
        {"core/lib/b.ex", "defmodule B do\nend\n"}
      ]

      assert Spdx.check_files(files) == [
               {"core/lib/b.ex", :missing},
               {"sdk/lib/a.ex", {:mismatch, "AGPL-3.0-only", "Apache-2.0"}}
             ]
    end

    test "takes licenses from REUSE.toml annotations when a file has no header" do
      annotations = [
        %{paths: ["spec/priv/**"], license: "Apache-2.0", copyright: ["x"]},
        %{paths: ["core/x.json"], license: "Apache-2.0", copyright: ["x"]},
        %{paths: ["plugins/webmap/priv/vendor/**"], license: "BSD-2-Clause", copyright: ["y"]},
        %{paths: ["plugins/webmap/priv/vendor/bad.js"], license: "GPL-3.0-only", copyright: ["z"]}
      ]

      files = [
        {"spec/priv/schemas/map.schema.json", "{}"},
        {"core/x.json", "{}"},
        {"core/y.json", "{}"},
        {"plugins/webmap/priv/vendor/leaflet.js", "/* Leaflet */"},
        {"plugins/webmap/priv/vendor/bad.js", ""},
        {"plugins/webmap/priv/vendor/own.js", "// SPDX-License-Identifier: MIT\n"},
        {"plugins/webmap/priv/app.js", "// SPDX-License-Identifier: BSD-2-Clause\n"}
      ]

      assert Spdx.check_files(files, annotations) == [
               {"core/x.json", {:mismatch, "Apache-2.0", "AGPL-3.0-only"}},
               {"core/y.json", :missing},
               {"plugins/webmap/priv/app.js", {:mismatch, "BSD-2-Clause", "AGPL-3.0-only"}},
               {"plugins/webmap/priv/vendor/bad.js", {:vendored_license, "GPL-3.0-only"}}
             ]
    end

    test "a header wins over an annotation" do
      annotations = [%{paths: ["core/**"], license: "MIT", copyright: ["x"]}]
      assert Spdx.check_files([{"core/a.ex", header("AGPL-3.0-only")}], annotations) == []
    end

    property "the report does not depend on the order of the files" do
      check all(
              files <-
                map(
                  list_of(
                    tuple({
                      map(string(:alphanumeric, min_length: 1), &("core/lib/" <> &1 <> ".ex")),
                      member_of(["", header("MIT"), header("AGPL-3.0-only")])
                    }),
                    max_length: 20
                  ),
                  &Enum.uniq_by(&1, fn {path, _} -> path end)
                ),
              seed <- integer()
            ) do
        shuffled = files |> Enum.sort_by(&:erlang.phash2({&1, seed}))
        assert Spdx.check_files(shuffled) == Spdx.check_files(files)
      end
    end
  end

  describe "list_files/1" do
    @tag :tmp_dir
    test "lists checked files sorted and skips build folders", %{tmp_dir: dir} do
      for path <-
            ~w(b.md a/x.ex a/deps/y.ex a/_build/z.ex a/tmp/t.ex LICENSES/l.md notes.txt c/S.java c/s.json) do
        File.mkdir_p!(Path.dirname(Path.join(dir, path)))
        File.write!(Path.join(dir, path), "")
      end

      assert Spdx.list_files(dir) == ["a/x.ex", "b.md", "c/S.java", "c/s.json"]
    end
  end
end
