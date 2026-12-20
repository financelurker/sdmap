# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.ReleaseTest do
  use ExUnit.Case, async: true

  alias SdmapCli.Release

  @root Path.expand("../..", __DIR__)

  test "the license texts of the release exist in the repository" do
    for file <- Release.license_files() do
      assert File.regular?(Path.join(@root, file.source)), file.source
    end

    targets = Enum.map(Release.license_files(), & &1.target)
    assert targets == Enum.sort(targets)
    assert targets == Enum.uniq(targets)
  end

  test "lists every application once, sorted by name, with its origin and license" do
    list =
      Release.dependencies([
        {:sdmap_spec, "0.0.0-dev", ["Apache-2.0", "CC-BY-4.0"]},
        {:kernel, "11.0.5", nil},
        {:erts, "17.1.3", nil},
        {:logger, "1.20.5", nil},
        {:sdmap_cli, "0.0.0-dev", ["AGPL-3.0-only"]}
      ])

    rows = list |> String.split("\n") |> Enum.filter(&String.starts_with?(&1, "| `"))

    assert rows == [
             "| `erts` | 17.1.3 | Erlang/OTP | Apache-2.0 |",
             "| `kernel` | 11.0.5 | Erlang/OTP | Apache-2.0 |",
             "| `logger` | 1.20.5 | Elixir | Apache-2.0 |",
             "| `sdmap_cli` | 0.0.0-dev | SDMap | AGPL-3.0-only |",
             "| `sdmap_spec` | 0.0.0-dev | SDMap | Apache-2.0, CC-BY-4.0 |"
           ]
  end

  test "the list does not depend on the order of the applications" do
    apps = [{:stdlib, "8.1.3", nil}, {:sdmap_core, "1.0.0", ["AGPL-3.0-only"]}, {:erts, "1", nil}]

    for permutation <- [apps, Enum.reverse(apps), tl(apps) ++ [hd(apps)]] do
      assert Release.dependencies(permutation) == Release.dependencies(apps)
    end
  end

  test "refuses an application outside Elixir and Erlang/OTP without a license" do
    assert_raise ArgumentError, ~r/sdmap_new declares no license/, fn ->
      Release.dependencies([{:sdmap_new, "0.1.0", nil}])
    end
  end
end
