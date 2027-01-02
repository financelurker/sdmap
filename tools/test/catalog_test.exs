# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.CatalogTest do
  use ExUnit.Case, async: true

  alias SdmapTools.Catalog

  doctest Catalog

  # A change to these projects runs this test (see SdmapTools.Affected).
  @root Path.expand("../../plugins/js/../..", __DIR__)

  defp line(columns), do: Enum.join(columns, "\t")

  test "every construct in the catalogs has a decision, and a test once it is evaluated" do
    assert Catalog.problems(@root) == []
  end

  test "says what an entry lacks" do
    text =
      Enum.join(
        [
          "# stage: 2",
          line(~w(a b kind evaluate 2 text) ++ [""]),
          line(~w(a c kind maybe 1 text) ++ [""]),
          line(["a", "d", "kind", "none", "", "", ""]),
          line(~w(a d kind none 1 text) ++ [""]),
          line(~w(a e kind evaluate 3 text) ++ [""]),
          line(~w(a f))
        ],
        "\n"
      )

    assert Catalog.check(text) ==
             {[
                {3, "a c has the unknown decision maybe"},
                {4, "a d has no meaning"},
                {4, "a d has no stage"},
                {5, "a d is there twice or not in its place"},
                {7, "has 2 columns instead of 7"}
              ], [{2, {"a", "b"}}]}

    assert {[{1, "the line `# stage: N` is missing"}], []} = Catalog.check("")
  end

  @tag :tmp_dir
  test "finds the entries without a test, and tests without an entry", %{tmp_dir: root} do
    for {path, text} <- %{
          "libs/x/priv/catalog/x.tsv" =>
            "# stage: 1\na\tb\tk\tevaluate\t1\tm\t\na\tc\tk\tevaluate\t1\tm\t\n",
          "libs/x/test/x_test.exs" => "@tag catalog: [{\"a\", ~w(b d)}]",
          "core/test/y_test.exs" => "test \"y\""
        } do
      path = Path.join(root, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, text)
    end

    assert Catalog.problems(root) == [
             "libs/x/priv/catalog/x.tsv:3: a c has no test",
             "a test names a d, which no catalog has"
           ]
  end
end
