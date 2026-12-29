# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.LicensesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapTools.Licenses

  defp entry(dep, scm, licenses), do: %{project: "core", dep: dep, scm: scm, licenses: licenses}

  test "parses mix.lock without evaluating it" do
    lock = """
    %{
      "jason": {:hex, :jason, "1.4.5", "abc", [:mix], [], "hexpm", "def"},
      "x": {:git, "https://example.com/x.git", "abc", []},
    }
    """

    assert Licenses.parse_lock(lock) == {:ok, [{"jason", :hex}, {"x", :git}]}
    assert Licenses.parse_lock("") == {:ok, []}
    assert {:error, _} = Licenses.parse_lock("System.halt()")
  end

  test "checks vendored files against the allowlist" do
    files = [
      {"v/vendor/a.js", "BSD-2-Clause"},
      {"v/vendor/c.js", nil},
      {"v/vendor/b.js", "GPL-2.0-only"}
    ]

    assert Licenses.check_vendored(files) == [
             {"v/vendor/b.js", {:vendored, "GPL-2.0-only"}},
             {"v/vendor/c.js", {:vendored, nil}}
           ]
  end

  test "accepts allowed licenses and reports everything else" do
    entries = [
      entry("ok", :hex, ["MIT"]),
      entry("dual", :hex, ["Apache-2.0", "MIT"]),
      entry("gpl", :hex, ["GPL-3.0-only"]),
      entry("mixed", :hex, ["MIT", "LGPL-2.1-only"]),
      entry("none", :hex, []),
      entry("missing", :hex, :not_fetched),
      entry("git", :git, :not_fetched)
    ]

    assert Licenses.check_entries(entries) == [
             {"core", "git", {:not_hex, :git}},
             {"core", "gpl", {:license, ["GPL-3.0-only"]}},
             {"core", "missing", :not_fetched},
             {"core", "mixed", {:license, ["MIT", "LGPL-2.1-only"]}},
             {"core", "none", {:license, []}}
           ]
  end

  @tag :tmp_dir
  test "reads licenses from fetched Hex metadata", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "core/deps/jason"))
    File.write!(Path.join(dir, "core/mix.lock"), ~s|%{"jason": {:hex, :jason, "1.4.5"}}|)

    File.write!(
      Path.join(dir, "core/deps/jason/hex_metadata.config"),
      ~s|{<<"licenses">>,[<<"Apache-2.0">>]}.\n|
    )

    assert Licenses.read_entries(dir, "core") ==
             {:ok, [%{project: "core", dep: "jason", scm: :hex, licenses: ["Apache-2.0"]}]}
  end

  @tag :tmp_dir
  test "reads npm packages and their licenses from package-lock.json", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "t"))

    File.write!(Path.join(dir, "t/package-lock.json"), ~S"""
    {"lockfileVersion": 3, "packages": {
      "": {"name": "t", "license": "AGPL-3.0-only"},
      "node_modules/b": {"resolved": "https://registry.npmjs.org/b/-/b-1.0.0.tgz", "license": "MIT"},
      "node_modules/b/node_modules/@s/a": {"resolved": "https://example.com/a.tgz", "license": "ISC"},
      "node_modules/c": {"resolved": "https://registry.npmjs.org/c/-/c-1.0.0.tgz"}
    }}
    """)

    assert {:ok, entries} = Licenses.read_npm_entries(dir, "t/package-lock.json")

    assert entries == [
             %{project: "t", dep: "@s/a", scm: :unknown, licenses: ["ISC"]},
             %{project: "t", dep: "b", scm: :npm, licenses: ["MIT"]},
             %{project: "t", dep: "c", scm: :npm, licenses: []}
           ]

    assert Licenses.check_entries(entries) == [
             {"t", "@s/a", {:not_hex, :unknown}},
             {"t", "c", {:license, []}}
           ]

    File.write!(Path.join(dir, "t/package-lock.json"), "[]")
    assert {:error, _} = Licenses.read_npm_entries(dir, "t/package-lock.json")
  end

  property "the report does not depend on the order of the entries" do
    check all(
            entries <-
              list_of(
                tuple(
                  {string(:alphanumeric), member_of([:hex, :git]),
                   member_of([["MIT"], ["GPL-3.0-only"], :not_fetched])}
                ),
                max_length: 20
              ),
            seed <- integer()
          ) do
      entries = Enum.map(entries, fn {d, s, l} -> entry(d, s, l) end)
      shuffled = Enum.sort_by(entries, &:erlang.phash2({&1, seed}))
      assert Licenses.check_entries(shuffled) == Licenses.check_entries(entries)
    end
  end

  test "BlueOak-1.0.0 is allowed only for JavaScript test tools" do
    entry = %{project: "t", dep: "d", scm: :npm, licenses: ["BlueOak-1.0.0"]}
    assert Licenses.check_entries([entry]) == []

    assert Licenses.check_entries([%{entry | scm: :hex}]) ==
             [{"t", "d", {:license, ["BlueOak-1.0.0"]}}]
  end
end
