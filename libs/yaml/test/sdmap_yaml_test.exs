# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapYamlTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest SdmapYaml

  test "reports and skips what it does not follow" do
    yaml = """
    base: &base
      timeout: 5
    service:
      <<: *base
      name: x
    ? complex
    : value
    \tbad: tab
    just a scalar line
    after: ok
    """

    {entries, problems} = SdmapYaml.entries(yaml)

    assert Enum.map(entries, & &1.path) == [["base", "timeout"], ["service", "name"], ["after"]]

    assert problems == [{4, :merge_key}, {6, :complex_key}, {8, :tab_indent}, {9, :unknown}]
  end

  test "limits the nesting depth" do
    deep = Enum.map_join(0..99, "\n", &(String.duplicate(" ", &1) <> "k#{&1}:"))
    {entries, problems} = SdmapYaml.entries(deep <> " leaf")
    assert entries == []
    assert [{65, :too_deep}] = problems
  end

  property "never raises, and every entry has keys" do
    check all(
            text <-
              list_of(
                one_of([
                  constant("a:"),
                  constant("  b: 1"),
                  constant("- x"),
                  constant("---"),
                  constant("? k"),
                  constant("\"q\\\"k\": v"),
                  constant("<<: *x"),
                  string(:printable, max_length: 20)
                ]),
                max_length: 30
              )
              |> map(&Enum.join(&1, "\n"))
          ) do
      {entries, problems} = SdmapYaml.entries(text)
      assert Enum.all?(entries, &(&1.path != []))
      assert Enum.all?(problems, fn {n, _} -> is_integer(n) and n > 0 end)
    end
  end

  test "a sequence belongs to the key above it, at the same indentation too" do
    {entries, []} = SdmapYaml.entries("a:\n  b:\n  - x\n  c:\n    - y: 1\n")
    assert Enum.map(entries, & &1.path) == [["a", "b"], ["a", "c"]]
  end

  test "keys keep their dots and slashes" do
    {entries, []} =
      SdmapYaml.entries("packages:\n  '@a/b@1.0.0':\n    resolution: {integrity: x}\n")

    assert entries == [
             %{path: ["packages", "@a/b@1.0.0", "resolution"], value: nil, document: 0}
           ]
  end

  test "entries have values only for scalars on the key's own line" do
    yaml = """
    plain: some value # comment
    hash: a#b
    anchored: &a value
    tagged: !!str 42
    alias: *a
    block: |
      text
    folded: first
      second
    single: 'it''s'
    double: "tab\\there"
    broken: "open
    after: 'x' y
    empty:
    nul: null
    list:
      - a
    """

    {entries, []} = SdmapYaml.entries(yaml)

    assert Map.new(entries, &{hd(&1.path), &1.value}) == %{
             "plain" => "some value",
             "hash" => "a#b",
             "anchored" => "value",
             "tagged" => "42",
             "alias" => nil,
             "block" => nil,
             "folded" => nil,
             "single" => "it's",
             "double" => "tab\there",
             "broken" => nil,
             "after" => nil,
             "nul" => nil,
             "list" => nil
           }
  end
end
