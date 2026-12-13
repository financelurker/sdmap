# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmTools.SpdxTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmTools.Spdx

  defp header(id), do: "# SPDX-FileCopyrightText: 2026 x\n# SPDX-License-Identifier: #{id}\n"

  describe "declared_license/1" do
    test "reads the identifier from a comment or an HTML comment" do
      assert Spdx.declared_license(header("MIT") <> "code") == "MIT"

      assert Spdx.declared_license("<!--\nSPDX-License-Identifier: CC-BY-4.0\n-->\n") ==
               "CC-BY-4.0"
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
        {"spec/lib/a.ex", header("Apache-2.0")},
        {"spec/README.md", "<!--\nSPDX-License-Identifier: CC-BY-4.0\n-->"},
        {"plugins/git/lib/a.ex", header("AGPL-3.0-only")},
        {"README.md", "<!--\nSPDX-License-Identifier: AGPL-3.0-only\n-->"}
      ]

      assert Spdx.check_files(files) == []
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

    property "the report does not depend on the order of the files" do
      check all(
              files <-
                uniq_list_of(
                  tuple({
                    map(string(:alphanumeric, min_length: 1), &("core/lib/" <> &1 <> ".ex")),
                    member_of(["", header("MIT"), header("AGPL-3.0-only")])
                  }),
                  uniq_fun: &elem(&1, 0),
                  max_length: 20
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
      for path <- ~w(b.md a/x.ex a/deps/y.ex a/_build/z.ex a/tmp/t.ex LICENSES/l.md notes.txt) do
        File.mkdir_p!(Path.dirname(Path.join(dir, path)))
        File.write!(Path.join(dir, path), "")
      end

      assert Spdx.list_files(dir) == ["a/x.ex", "b.md"]
    end
  end
end
