# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapNpm.LockTest do
  # Call counting is process wide, so this runs alone.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapNpm.Lock
  alias SdmapTest.CallCount

  # The same project, locked by each package manager. The files are as the
  # package managers wrote them.
  @locks %{
    "npm1.json" => "package-lock.json",
    "npm3.json" => "package-lock.json",
    "yarn1.lock" => "yarn.lock",
    "yarn4.lock" => "yarn.lock",
    "pnpm7.yaml" => "pnpm-lock.yaml",
    "pnpm8.yaml" => "pnpm-lock.yaml",
    "pnpm9.yaml" => "pnpm-lock.yaml"
  }

  @root [
    {"@angular/core", "19.2.0", "@angular/core@19.2.0"},
    {"ansi-styles", "^6.0.0", "ansi-styles@6.2.3"},
    {"chalk", "^4.1.0", "chalk@4.1.2"},
    {"fsevents", "^2.3.0", "fsevents@2.3.3"},
    {"lodash-alias", "npm:lodash@^4.17.0", "lodash@4.18.1"},
    {"typescript", "~5.8.0", "typescript@5.8.3"}
  ]

  for {fixture, file} <- @locks do
    describe fixture do
      setup do
        content = File.read!(Path.join(__DIR__, "fixtures/locks/#{unquote(fixture)}"))
        {:ok, lock} = Lock.parse(unquote(file), content)
        %{lock: lock}
      end

      @tag catalog: [
             {"package-lock.json", ["all packages"]},
             {"pnpm-lock.yaml", ["all packages"]},
             {"yarn.lock", ["all packages"]}
           ]
      test "gives the root folder what was installed for it", %{lock: lock} do
        for {name, range, expected} <- @root,
            do: assert(found(lock, {:folder, ""}, name, range) == expected)
      end

      test "gives a folder its own version", %{lock: lock} do
        assert found(lock, {:folder, "packages/lib"}, "ansi-styles", "^3.2.0") ==
                 "ansi-styles@3.2.1"
      end

      test "finds all that the packages ask for", %{lock: lock} do
        for {key, package} <- lock.packages, {name, range, _} <- package.needs do
          assert {:package, _} = Lock.target(lock, key, name, range), "#{key} needs #{name}"
        end

        {_, debug} = Enum.find(lock.packages, fn {_, p} -> p.name == "debug" end)
        assert [{"ms", _, false} | _] = debug.needs
        {_, old} = Enum.find(lock.packages, fn {_, p} -> p.version == "3.2.1" end)
        assert [{"color-convert", _, false}] = old.needs
      end

      test "does not find what nobody installed", %{lock: lock} do
        assert Lock.target(lock, {:folder, ""}, "missing", "1.0.0") == nil
      end
    end
  end

  test "leads to another folder of the project, where the file names it" do
    for {fixture, file} <- @locks, fixture != "yarn1.lock" do
      {:ok, lock} = Lock.parse(file, File.read!(Path.join(__DIR__, "fixtures/locks/#{fixture}")))

      assert Lock.target(lock, {:folder, ""}, "@demo/lib", "workspace:*") ==
               {:folder, "packages/lib"}
    end
  end

  test "refuses what is no lock file" do
    for file <- Lock.files(),
        content <- ["", "{}", "[]", "x", <<255>>],
        do: assert(Lock.parse(file, content) == {:error, :invalid})
  end

  property "never raises" do
    check all(
            file <- member_of(Lock.files()),
            start <-
              member_of(["", "# yarn lockfile v1\n", "__metadata:\n", "lockfileVersion: 9\n"]),
            parts <-
              list_of(
                member_of(
                  ["a@^1", "\"@a/b@1\"", ":", "\n", "  ", "    ", "version", " ", "\"", "@"] ++
                    [
                      "packages:",
                      "snapshots:",
                      "importers:",
                      "dependencies:",
                      "link:../x",
                      "/",
                      ","
                    ]
                ),
                max_length: 40
              )
          ) do
      with {:ok, lock} <- Lock.parse(file, start <> Enum.join(parts)),
           {key, %{needs: needs}} <- lock.packages,
           {name, range, _} <- needs,
           do: Lock.target(lock, key, name, range)
    end
  end

  test "values of an unexpected type are left out" do
    json = ~s({"packages": {"node_modules/a": {"version": 1, "license": {}, "dependencies": []},
      "node_modules/b": 1, "node_modules/c": {"link": true, "resolved": 2}}})

    assert {:ok, lock} = Lock.parse("package-lock.json", json)

    assert lock.packages["node_modules/a"] ==
             %{name: "a", version: nil, license: nil, needs: []}
  end

  test "the work grows with the number of packages" do
    for {file, text} <- [
          {"package-lock.json", &npm/1},
          {"yarn.lock", &yarn/1},
          {"pnpm-lock.yaml", &pnpm/1}
        ] do
      assert calls(file, text.(400)) / calls(file, text.(200)) < 2.2, file
    end
  end

  defp calls(file, content) do
    modules = [SdmapYaml, Enum, String, Map] ++ [Lock, Lock.Npm, Lock.Yarn, Lock.Pnpm]

    CallCount.total(modules, fn ->
      {:ok, lock} = Lock.parse(file, content)

      for {key, package} <- lock.packages,
          {name, range, _} <- package.needs,
          do: {:package, _} = Lock.target(lock, key, name, range)
    end)
  end

  # N packages that each need the next one.
  defp npm(n) do
    packages =
      for i <- 1..n, into: %{} do
        needs = if i < n, do: %{"p#{i + 1}" => "1.0.0"}, else: %{}
        {"node_modules/p#{i}", %{"version" => "1.0.0", "dependencies" => needs}}
      end

    JSON.encode!(%{"lockfileVersion" => 3, "packages" => packages})
  end

  defp yarn(n) do
    "# yarn lockfile v1\n" <>
      Enum.map_join(1..n, fn i ->
        needs = if i < n, do: "  dependencies:\n    p#{i + 1} \"1.0.0\"\n", else: ""
        "\np#{i}@1.0.0:\n  version \"1.0.0\"\n" <> needs
      end)
  end

  defp pnpm(n) do
    "lockfileVersion: '9.0'\nsnapshots:\n" <>
      Enum.map_join(1..n, fn i ->
        if i < n,
          do: "  p#{i}@1.0.0:\n    dependencies:\n      p#{i + 1}: 1.0.0\n",
          else: "  p#{i}@1.0.0: {}\n"
      end)
  end

  defp found(lock, from, name, range) do
    {:package, key} = Lock.target(lock, from, name, range)
    "#{lock.packages[key].name}@#{lock.packages[key].version}"
  end
end
