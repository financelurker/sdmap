# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../libs/spring_config/test/support/bundling.ex", __DIR__)

defmodule SdmapJavaIo.AnalyzerTest do
  use ExUnit.Case, async: true

  import SdmapJavaIo.TestHelper

  alias SdmapJavaIo.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  @golden Path.expand("golden/file-app.jsonl", __DIR__)

  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    Enum.map_join(elements ++ links ++ diagnostics, &(CanonicalJson.encode!(&1) <> "\n"))
  end

  defp analyze(input) do
    {:ok, c} = Analyzer.analyze(input)
    c
  end

  # Each link as {method, type, dataset}, by keys.
  defp uses(input, c) do
    names = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

    for l <- c.links, into: MapSet.new() do
      method = names[l.from] |> String.split(".") |> List.last() |> String.split("(") |> hd()
      {method, l.type, names[l.to]}
    end
  end

  setup_all do
    input = input()
    c = analyze(input)
    %{input: input, c: c, uses: uses(input, c)}
  end

  test "matches the golden file for the file app", %{c: c} do
    actual = canonical(c)
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "a fixed file name is the contract, a varying one its folder with patterns", %{
    c: c,
    uses: u
  } do
    assert {"OrderExport#report", "writes", "file - /var/reports/daily.txt"} in u
    assert {"OrderImport#backup", "writes", "file - /data/backup/"} in u
    assert {"OrderImport#legacy", "reads", "file - /in/{}/orders.csv"} in u

    backup = Enum.find(c.elements, &(&1.key == "file - /data/backup/"))
    assert backup.type == "dataset"
    assert backup.attributes["file"] == %{"path" => "/data/backup/", "patterns" => ["{}.csv"]}

    assert backup.attributes["contract"] ==
             SdmapSpec.Contract.attribute("data", "file", nil, "/data/backup/")
  end

  test "a listed folder carries the glob it is listed with", %{c: c, uses: u} do
    assert {"OrderImport#scan", "reads", "file - /in/orders/"} in u
    assert {"OrderImport#manual", "reads", "file - /in/manual/"} in u
    assert {"OrderImport#count", "reads", "file - data/"} in u

    orders = Enum.find(c.elements, &(&1.key == "file - /in/orders/"))
    assert orders.attributes["file"]["patterns"] == ["*.csv", "{}", "{}.csv"]
  end

  test "copy reads its source and writes its target; RandomAccessFile reads and writes", %{
    uses: u
  } do
    assert {"OrderImport#backup", "reads", "file - /in/orders/"} in u
    assert {"OrderImport#index", "reads", "file - /var/lib/files/index.db"} in u
    assert {"OrderImport#index", "writes", "file - /var/lib/files/index.db"} in u
  end

  test "channels write with a writing option and read otherwise; archives are read", %{
    uses: u
  } do
    assert {"OrderJournal#append", "writes", "file - /var/lib/files/journal.log"} in u
    refute {"OrderJournal#append", "reads", "file - /var/lib/files/journal.log"} in u
    assert {"OrderJournal#batch", "reads", "file - /in/batches/today.bin"} in u
    assert {"OrderJournal#peek", "reads", "file - /in/orders/"} in u
    refute {"OrderJournal#peek", "writes", "file - /in/orders/"} in u
    assert {"OrderJournal#entries", "reads", "file - /in/archives/"} in u
    assert {"OrderJournal#inbox", "reads", "file - /in/inbox/"} in u
  end

  test "Apache Commons IO and Guava read and write files like the JDK", %{uses: u} do
    # FileUtils.getFile("/data", "invoices", id + ".txt")
    assert {"LibraryExport#invoice", "writes", "file - /data/invoices/"} in u
    assert {"LibraryExport#rates", "reads", "file - /etc/shop/rates.csv"} in u
    # copyFileToDirectory reads its source and writes the target folder.
    assert {"LibraryExport#publish", "reads", "file - /data/invoices/"} in u
    assert {"LibraryExport#publish", "writes", "file - /out/invoices/"} in u
    assert {"LibraryExport#cleanup", "writes", "file - /tmp/export"} in u
    # Guava's write(data, file) writes its second argument.
    assert {"LibraryExport#snapshot", "writes", "file - /data/snapshots/"} in u
    assert {"LibraryExport#latest", "reads", "file - /data/snapshots/latest.bin"} in u
    # copy(file, stream) reads the file; the stream is no file.
    assert {"LibraryExport#stream", "reads", "file - /data/snapshots/latest.bin"} in u
    refute Enum.any?(u, &match?({"LibraryExport#stream", "writes", _}, &1))
  end

  test "a configured folder gives one contract per profile, with its provenance", %{
    c: c,
    uses: u
  } do
    assert {"OrderExport#export", "writes", "file - /data/export/orders/"} in u
    assert {"OrderExport#export", "writes", "file - export/orders/"} in u

    local = Enum.find(c.elements, &(&1.key == "file - export/orders/"))

    assert local.attributes["resolved_from"] == [
             %{
               "part" => "address",
               "key" => "export.dir",
               "file" => "BOOT-INF/classes/application.yml",
               "profile" => "local"
             }
           ]
  end

  test "a class file is read for a field only if a constructor has `@Value` at a parameter" do
    test = self()

    others = fn class ->
      send(test, {:read, class.key})
      {:error, :missing}
    end

    for {type, read?} <- [
          {"org.Other", false},
          {"org.springframework.beans.factory.annotation.Value", true}
        ] do
      class = Element.new("unit", "a", "Box")
      annotations = [nil, [%{"type" => type, "values" => %{"value" => "${dir}"}}]]

      made =
        Element.new("function", "a", "Box#<init>(ILjava/lang/String;)V",
          attributes: %{"parameter_annotations" => annotations}
        )

      app = %{classes: %{"Box" => %{class: class, methods: %{made.key => made}}}, others: others}
      assert Analyzer.field_text(app, {"Box", "dir", "Ljava/lang/String;"}) == nil
      if read?, do: assert_received({:read, "Box"}), else: refute_received({:read, _})
    end
  end

  test "a path passed as a parameter belongs to the caller that passes it", %{uses: u} do
    # archive(file) is called from archiveAll(name) with /data/export/orders/<name>.
    assert {"OrderExport#archiveAll", "writes", "file - /data/export/orders/"} in u
    refute {"OrderExport#archive", "writes", "file - /data/export/orders/"} in u
    assert {"OrderExport#archive", "writes", "file - /data/archive/"} in u
  end

  test "a file handed on is sure only if every way uses it", %{input: input, c: c} do
    assert handed(input, c, "HandedFiles") == %{
             {"writes", "sure"} => nil,
             {"writes", "both"} => nil,
             {"writes", "possible"} => "possible",
             {"writes", "caught"} => "possible"
           }
  end

  test "links carry the lines of the calls", %{input: input, c: c} do
    names = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

    # A guess is only which code handles what the watched folder gets.
    for l <- c.links,
        do: assert(is_map_key(l.attributes, "heuristic") == (l.type == "handles"), names[l.to])

    [report] =
      for l <- c.links, names[l.to] == "file - /var/reports/daily.txt", do: l

    assert report.attributes["lines"] == [25]
    assert [_node] = report.attributes["nodes"]
  end

  test "a use names the call or the constructor that opens the file", %{input: input, c: c} do
    flows = Map.new(input.elements, &{&1.id, &1.attributes["control_flow"]})

    kinds =
      for l <- c.links, i <- Map.get(l.attributes, "nodes", []), uniq: true do
        node = Enum.at(flows[l.from]["nodes"], i)
        assert node["line"] in l.attributes["lines"]
        node["kind"]
      end

    assert Enum.sort(kinds) == ["call", "create"]
  end

  test "a path without a constant part is a warning, not a contract", %{c: c} do
    assert [warning] = c.diagnostics
    assert warning.code == :unresolved_file_path
    assert warning.severity == :warning
    assert warning.message =~ "OrderExport#discard"
    assert warning.location["element"] != nil
  end

  test "a writer of something other than a file is not a file access", %{uses: u} do
    refute Enum.any?(u, fn {method, _, _} -> method == "OrderImport#print" end)
  end

  test "a classpath resource reads the resource file, a relative name in the package first",
       %{uses: u} do
    assert {"Catalog#defaults", "reads_resource", "io/sdmap/files/catalog/defaults.properties"} in u
    assert {"Catalog#banner", "reads_resource", "banner.txt"} in u
  end

  test "a getter of a @ConfigurationProperties class stands for its key", %{c: c, uses: u} do
    assert {"CatalogExport#export", "writes", "file - /out/catalog/catalog.json"} in u

    export = Enum.find(c.elements, &(&1.key == "file - /out/catalog/catalog.json"))

    assert [%{"key" => "catalog.export-dir", "part" => "address"}] =
             export.attributes["resolved_from"]
  end

  test "a dataset an earlier analyzer added is linked to, not added again", %{
    input: input,
    c: c,
    uses: u
  } do
    # The spring analyzer found the file through Spring's Resource.
    assert Enum.any?(input.elements, &(&1.key == "file - /etc/catalog/overrides.json"))
    assert {"Catalog#localOverrides", "reads", "file - /etc/catalog/overrides.json"} in u
    known = MapSet.new(input.elements, & &1.id)
    refute Enum.any?(c.elements, &MapSet.member?(known, &1.id))
  end

  test "a watched folder and a folder a scheduled method lists are file triggers", %{
    c: c,
    uses: u
  } do
    assert {"DropWatcher#watch", "handles", "file - /exchange/drops/"} in u
    assert {"ManualPoller#poll", "handles", "file - /exchange/manual/"} in u
    assert {"ManualPoller#poll", "reads", "file - /exchange/manual/"} in u

    drops = Enum.find(c.elements, &(&1.type == "trigger" and &1.name == "/exchange/drops/"))

    assert drops.attributes["contract"] ==
             SdmapSpec.Contract.attribute("trigger", "file", nil, "/exchange/drops/")

    # Listing a folder without a schedule starts nothing.
    refute Enum.any?(u, &match?({"OrderImport#scan", "handles", _}, &1))
  end

  test "the result does not depend on the order of the input", %{input: input, c: c} do
    shuffled = %{
      input
      | elements: Enum.shuffle(input.elements),
        links: Enum.shuffle(input.links)
    }

    assert canonical(analyze(shuffled)) == canonical(c)
  end

  test "applies only where a method calls a file method", %{input: input} do
    assert Analyzer.applies?(input)

    refute Analyzer.applies?(%{
             input
             | elements: Enum.reject(input.elements, &(&1.type == "function"))
           })
  end

  test "a broken JAR is reported, not fatal", %{input: input} do
    broken = %{input | read: fn "app", "artifact" -> {:ok, "not a zip"} end}
    assert {:ok, c} = Analyzer.analyze(broken)
    assert [%{code: :invalid_jar, severity: :error}] = c.diagnostics
    assert c.elements == []
  end

  test "has no options" do
    assert Analyzer.validate_options(%{}) == :ok
    assert {:error, [{"/depth", _}]} = Analyzer.validate_options(%{"depth" => 3})
  end

  test "skips artifacts without a JAR, such as a Maven module that was not built" do
    input = input()
    unbuilt = SdmapSdk.Element.new("artifact", "app/core", "artifact")

    assert Analyzer.analyze(%{input | elements: [unbuilt | input.elements]}) ==
             Analyzer.analyze(input)
  end

  test "a module uses the files that the applications which bundle it configure" do
    input =
      SdmapTest.Bundling.in_applications(input(), %{
        "bill" => %{"application.yml" => "export.dir: /bill/out\n"},
        "shop" => %{"application.yml" => "export.dir: /shop/out\n"}
      })

    found = for {"OrderExport#export", "writes", file} <- uses(input, analyze(input)), do: file
    assert Enum.sort(found) == ["file - /bill/out/", "file - /shop/out/"]
  end
end
