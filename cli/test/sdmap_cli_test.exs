# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @fixture Path.expand("../../plugins/jar/test/fixtures/sample-app/sample-app.jar", __DIR__)
  @golden Path.expand("golden/sample-app.map.jsonl", __DIR__)

  @moduletag :tmp_dir

  defp setup_project(dir, mode \\ "refreshed", revision \\ nil) do
    File.cp!(@fixture, Path.join(dir, "app.jar"))

    source =
      %{
        "id" => "app",
        "type" => "jar",
        "mode" => mode,
        "options" => %{"path" => "app.jar"}
      }
      |> then(&if(revision, do: Map.put(&1, "revision", revision), else: &1))

    config = %{
      "config_version" => "0.1.0",
      "name" => "Sample app",
      "snapshot" => "sdmap/snapshot",
      "sources" => [source],
      "analyzers" => [%{"type" => "jar"}, %{"type" => "spring"}],
      "outputs" => [
        %{"type" => "webmap", "path" => "sdmap/map"},
        %{"type" => "mermaid", "path" => "sdmap/mermaid"},
        %{"type" => "json", "path" => "sdmap/json"}
      ]
    }

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))
    path
  end

  # A diagram drawn from the map itself, not from the query index.
  defp from_map(kind, entry, config) do
    source = SdmapCli.Diagram.direct(SdmapCli.plugins(), config: config)
    {code, out, err} = SdmapCli.Diagram.execute(kind, entry, [config: config], source)
    {code, IO.iodata_to_binary(out), IO.iodata_to_binary(err)}
  end

  defp run(args) do
    parent = self()

    stderr =
      capture_io(:stderr, fn ->
        stdout = capture_io(fn -> send(parent, {:code, SdmapCli.run(args)}) end)
        send(parent, {:stdout, stdout})
      end)

    assert_received {:code, code}
    assert_received {:stdout, stdout}
    {code, stdout, stderr}
  end

  defp tree(dir) do
    for path <- Path.wildcard(Path.join(dir, "**/*"), match_dot: true),
        File.regular?(path),
        into: %{} do
      {Path.relative_to(path, dir), File.read!(path)}
    end
  end

  # The map as the json output writes it, one JSON value per line, for a
  # readable golden file: name and sources, then elements and links. The
  # snapshot id depends on the time of acquire, so it is masked; versions
  # of analyzers and spec are left out, so that a release does not change
  # the file.
  defp map_lines(dir) do
    data = dir |> Path.join("sdmap/json/map.json") |> File.read!() |> JSON.decode!()

    data =
      update_in(data["sources"], fn sources ->
        Enum.map(sources, &%{&1 | "snapshot" => "(masked)"})
      end)

    {nodes, data} = Map.pop(data, "elements")
    {links, data} = Map.pop(data, "links")
    data = Map.take(data, ["name", "sources"])
    Enum.map_join([data | nodes] ++ links, &(SdmapSpec.CanonicalJson.encode!(&1) <> "\n"))
  end

  test "maps the modules of a Maven project, built or not", %{tmp_dir: dir} do
    config = setup_project(dir)

    parent =
      "<parent><groupId>com.example</groupId><artifactId>shop</artifactId><version>1</version></parent>"

    for {path, pom} <- [
          {"pom.xml",
           "<groupId>com.example</groupId><artifactId>shop</artifactId><version>1</version>" <>
             "<packaging>pom</packaging><modules><module>app</module><module>core</module></modules>" <>
             "<profiles><profile><id>prod</id></profile></profiles>"},
          {"app/pom.xml",
           parent <>
             "<artifactId>app</artifactId><dependencies><dependency><groupId>com.example</groupId>" <>
             "<artifactId>core</artifactId><version>1</version></dependency><dependency>" <>
             "<groupId>org.x</groupId><artifactId>x</artifactId><version>2</version>" <>
             "</dependency></dependencies>"},
          {"core/pom.xml", parent <> "<artifactId>core</artifactId>"}
        ] do
      file = Path.join([dir, "shop", path])
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, "<project>#{pom}</project>")
    end

    File.mkdir_p!(Path.join(dir, "shop/app/target"))
    File.cp!(@fixture, Path.join(dir, "shop/app/target/app-1.jar"))

    source = %{"type" => "maven", "mode" => "refreshed", "id" => "shop"}

    source =
      Map.put(source, "options", %{"path" => "shop", "profiles" => ["prod"], "repository" => "m2"})

    json = config |> File.read!() |> JSON.decode!() |> Map.put("sources", [source])
    File.write!(config, JSON.encode!(json))

    assert {0, "", err} = run(["run", "--config", config])
    assert err =~ "warning[module_not_built]"
    map = JSON.decode!(File.read!(Path.join(dir, "sdmap/json/map.json")))
    assert SdmapSpec.validate(:map, map) == :ok

    assert for(%{"type" => "artifact"} = a <- map["elements"], do: a)
           |> Enum.map(&{&1["source"], &1["attributes"]["maven"]["built"]})
           |> Enum.sort() == [{"shop/app", true}, {"shop/core", false}]

    assert Enum.any?(map["elements"], &(&1["type"] == "unit" and &1["source"] == "shop/app"))

    by_id = Map.new(map["elements"], &{&1["id"], &1})

    assert for(%{"type" => "depends_on"} = l <- map["links"], do: by_id[l["to"]]["name"])
           |> Enum.sort() == ["core 1", "x 2"]
  end

  test "acquire and build the sample app into a web map", %{tmp_dir: dir} do
    config = setup_project(dir)
    # Steps go to standard error, as cargo writes them; standard output
    # stays empty.
    assert {0, "", err} = run(["acquire", "--config", config])
    assert err =~ ~r/^    Acquired 1 source in \d+\.\d s\n\n    Finished in \d+\.\d s\n$/
    assert {0, "", err} = run(["build", "--config", config])
    assert err =~ ~r/^       Built map Sample app, \d+ elements, \d+ links in /m
    assert err =~ ~r/^       Wrote \S*sdmap\/map, \S*sdmap\/mermaid, \S*sdmap\/json in /m
    written = File.read!(Path.join(dir, "sdmap/json/map.json"))

    # Built again, the map comes from the cache and the outputs stay as they
    # are; without the cache, the build analyzes and writes them.
    assert {0, "", err} = run(["build", "--config", config])
    assert err =~ ~r/^      Reused cached map in \d+\.\d s \(snapshot unchanged\)$/m

    assert err =~
             ~r/^        Kept \S*sdmap\/map, \S*sdmap\/mermaid, \S*sdmap\/json \(unchanged\)$/m

    refute err =~ "Wrote"
    assert File.read!(Path.join(dir, "sdmap/json/map.json")) == written
    File.rm_rf!(Path.join(dir, "sdmap/cache"))
    assert {0, "", err} = run(["build", "--config", config])
    assert err =~ ~r/^    Analyzed \d+ analyzers in /m
    refute err =~ "unchanged"

    assert File.exists?(Path.join(dir, "sdmap/map/index.html"))
    # Beside the web map, what links it to other maps: none, by --config.
    assert File.read!(Path.join(dir, "sdmap/map.across.js")) ==
             ~s|SDMAP_ACROSS({"from":{},"maps":{},"to":{}});\n|

    assert File.read!(Path.join(dir, "sdmap/mermaid/README.md")) =~ "```mermaid\n"
    assert File.read!(Path.join(dir, "sdmap/mermaid.across.md")) =~ "No flow of the map goes on"

    map = JSON.decode!(File.read!(Path.join(dir, "sdmap/json/map.json")))
    assert SdmapSpec.validate(:map, map) == :ok
    assert map["name"] == "Sample app"

    assert for(a <- map["analyzers"], do: {a["type"], a["status"]}) == [
             {"beam", "not_applicable"},
             {"beam_io", "not_applicable"},
             {"flyway", "not_applicable"},
             {"grpc_fallback", "not_applicable"},
             {"grpc_java", "not_applicable"},
             {"grpc_spring", "not_applicable"},
             {"html", "ran"},
             {"jar", "ran"},
             {"java_cli", "not_applicable"},
             {"java_external", "ran"},
             {"java_http", "not_applicable"},
             {"java_io", "not_applicable"},
             {"java_jdbc", "not_applicable"},
             {"java_kafka", "not_applicable"},
             {"java_queue", "not_applicable"},
             {"jpa", "not_applicable"},
             {"js", "not_applicable"},
             {"js_code", "not_applicable"},
             {"lognet_grpc", "not_applicable"},
             {"maven", "not_applicable"},
             {"neo4j", "not_applicable"},
             {"npm", "not_applicable"},
             {"reactor", "not_applicable"},
             {"sdmap", "not_applicable"},
             {"spring", "ran"},
             {"ui", "not_applicable"}
           ]

    actual = map_lines(dir)
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "a product bundles the map of a module it contains", %{tmp_dir: dir} do
    # The module: the library inside the sample app, as its own SDMap project.
    module = Path.join(dir, "module")
    product = Path.join(dir, "product")
    File.mkdir_p!(module)
    File.mkdir_p!(product)

    {:ok, [{_, jar}]} =
      :zip.extract(String.to_charlist(@fixture), [
        {:file_list, [~c"BOOT-INF/lib/greeting-lib-1.0.0.jar"]},
        :memory
      ])

    File.write!(Path.join(module, "greeting-lib.jar"), jar)

    module_config =
      project_config(
        "Greeting lib",
        [
          %{
            "id" => "lib",
            "type" => "jar",
            "mode" => "refreshed",
            "options" => %{"path" => "greeting-lib.jar"}
          }
        ],
        [%{"type" => "jar"}]
      )

    File.write!(Path.join(module, "sdmap.json"), JSON.encode!(module_config))
    assert {0, "", _} = run(["run", "--config", Path.join(module, "sdmap.json")])

    File.cp!(@fixture, Path.join(product, "app.jar"))

    product_config =
      project_config(
        "Sample app",
        [
          %{
            "id" => "app",
            "type" => "jar",
            "mode" => "refreshed",
            "options" => %{"path" => "app.jar"}
          },
          %{
            "id" => "greeting",
            "type" => "sdmap",
            "mode" => "refreshed",
            "options" => %{"path" => "../module/sdmap/json", "include" => "bundle"}
          }
        ],
        [%{"type" => "jar"}, %{"type" => "spring"}, %{"type" => "sdmap"}]
      )

    File.write!(Path.join(product, "sdmap.json"), JSON.encode!(product_config))
    assert {0, "", _} = run(["run", "--config", Path.join(product, "sdmap.json")])

    map = JSON.decode!(File.read!(Path.join(product, "sdmap/json/map.json")))
    assert SdmapSpec.validate(:map, map) == :ok

    [library] = for e <- map["elements"], e["type"] == "library", do: e

    assert %{
             "name" => "Greeting lib",
             "purl" => "pkg:maven/io.sdmap/greeting-lib@1.0.0",
             "include" => "bundle",
             "path" => "../module/sdmap/json"
           } = library["attributes"]["map"]

    assert library["attributes"]["map"]["sha256"] == library["attributes"]["sha256"]

    bundled = for e <- map["elements"], e["source"] == "greeting", do: e
    assert Enum.any?(bundled, &(&1["type"] == "unit"))
    assert Enum.any?(bundled, &(&1["parent"] == library["id"]))

    for e <- bundled do
      assert %{"map" => "Greeting lib", "id" => _} = e["attributes"]["origin"]
    end
  end

  test "an entry of one module leads to what another module does", %{tmp_dir: dir} do
    modules = Path.expand("../../plugins/jar/test/fixtures/modules", __DIR__)

    sources =
      for id <- ["core", "web"] do
        File.cp!(Path.join(modules, "modules-#{id}.jar"), Path.join(dir, "#{id}.jar"))

        %{
          "id" => id,
          "type" => "jar",
          "mode" => "refreshed",
          "options" => %{"path" => "#{id}.jar"}
        }
      end

    config = Path.join(dir, "sdmap.json")
    analyzers = for type <- ["jar", "jpa", "spring"], do: %{"type" => type}
    File.write!(config, JSON.encode!(project_config("Modules", sources, analyzers)))

    assert {0, "", _} = run(["run", "--config", config])
    assert {0, impact, _} = run(["query", "impact", "POST /notices", "--config", config])
    assert impact =~ "read «sql» notice"

    # The entity is in `core`, its repository in `web`.
    join = "function:io.sdmap.modules.web.MemberService#join(Lio/sdmap/modules/core/Member;)V"
    assert {0, impact, _} = run(["query", "impact", join, "--config", config])
    assert impact =~ "write «sql» Member"
  end

  defp project_config(name, sources, analyzers) do
    %{
      "config_version" => "0.1.0",
      "name" => name,
      "snapshot" => "sdmap/snapshot",
      "sources" => sources,
      "analyzers" => analyzers,
      "outputs" => [%{"type" => "json", "path" => "sdmap/json"}]
    }
  end

  test "without a list of analyzers, jar and spring start on their own", %{tmp_dir: dir} do
    listed = Path.join(dir, "listed")
    auto = Path.join(dir, "auto")
    File.mkdir_p!(listed)
    File.mkdir_p!(auto)

    {0, "", _} = run(["run", "--config", setup_project(listed)])

    config = setup_project(auto)
    doc = config |> File.read!() |> JSON.decode!() |> Map.delete("analyzers")
    File.write!(config, JSON.encode!(doc))
    {0, "", _} = run(["run", "--config", config])

    read = &(Path.join(&1, "sdmap/json/map.json") |> File.read!() |> JSON.decode!())
    assert read.(auto)["elements"] == read.(listed)["elements"]
    assert read.(auto)["analyzers"] == read.(listed)["analyzers"]
    assert map_lines(auto) == map_lines(listed)
  end

  @petclinic Path.expand(
               "../../plugins/jar/test/fixtures/petclinic-app/petclinic-app.jar",
               __DIR__
             )
  @petclinic_golden Path.expand("golden/petclinic-app.ui.md", __DIR__)

  test "documents the user interface of plain HTML pages end to end", %{tmp_dir: dir} do
    File.cp!(@petclinic, Path.join(dir, "app.jar"))

    source = %{
      "id" => "app",
      "type" => "jar",
      "mode" => "refreshed",
      "options" => %{"path" => "app.jar"}
    }

    config =
      "Pet clinic"
      |> project_config([source], [])
      |> Map.delete("analyzers")
      |> Map.put("outputs", [
        %{"type" => "mermaid", "path" => "sdmap/mermaid"},
        %{"type" => "json", "path" => "sdmap/json"}
      ])

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))

    {0, "", _} = run(["run", "--config", path])
    first = tree(Path.join(dir, "sdmap/mermaid"))
    File.rm_rf!(Path.join(dir, "sdmap/cache"))
    {0, "", _} = run(["build", "--config", path])
    assert tree(Path.join(dir, "sdmap/mermaid")) == first

    map = JSON.decode!(File.read!(Path.join(dir, "sdmap/json/map.json")))
    assert SdmapSpec.validate(:map, map) == :ok

    ran = for a <- map["analyzers"], a["status"] == "ran", do: a["type"]
    assert ran == ["html", "jar", "js", "spring", "ui"]

    # The README from the first section of the user interface on.
    [_, ui] = String.split(first["README.md"], "\n## UI › ", parts: 2)
    actual = "## UI › " <> ui
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@petclinic_golden, actual)

    assert actual == File.read!(@petclinic_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"

    assert actual =~ "s2 --> s0 : Edit Owner #183; ok\n"
    assert actual =~ "unserved\\_request: GET /owners/1/pets/new"

    # Declarative JavaScript and htmx: a function of the page, a
    # navigation and an htmx request are offered; the script is not read.
    assert actual =~ "button Delete Owner → script confirmDelete (on click)"
    assert actual =~ "GET /owners/1/visits (on click, target \\#visits, swap outerHTML)"
    assert actual =~ "script\\_not\\_analyzed"
  end

  @thymeleaf Path.expand(
               "../../plugins/jar/test/fixtures/petclinic-thymeleaf-app/petclinic-thymeleaf-app.jar",
               __DIR__
             )
  @thymeleaf_golden Path.expand("golden/petclinic-thymeleaf-app.ui.md", __DIR__)

  test "documents the user interface of Thymeleaf templates end to end", %{tmp_dir: dir} do
    File.cp!(@thymeleaf, Path.join(dir, "app.jar"))

    source = %{
      "id" => "app",
      "type" => "jar",
      "mode" => "refreshed",
      "options" => %{"path" => "app.jar"}
    }

    config =
      "Pet clinic"
      |> project_config([source], [])
      |> Map.delete("analyzers")
      |> Map.put("outputs", [
        %{"type" => "mermaid", "path" => "sdmap/mermaid"},
        %{"type" => "json", "path" => "sdmap/json"}
      ])

    path = Path.join(dir, "sdmap.json")
    File.write!(path, JSON.encode!(config))

    {0, "", _} = run(["run", "--config", path])
    first = tree(Path.join(dir, "sdmap/mermaid"))
    File.rm_rf!(Path.join(dir, "sdmap/cache"))
    {0, "", _} = run(["build", "--config", path])
    assert tree(Path.join(dir, "sdmap/mermaid")) == first

    map = JSON.decode!(File.read!(Path.join(dir, "sdmap/json/map.json")))
    assert SdmapSpec.validate(:map, map) == :ok

    [_, ui] = String.split(first["README.md"], "\n## UI › ", parts: 2)
    actual = "## UI › " <> ui
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@thymeleaf_golden, actual)

    assert actual == File.read!(@thymeleaf_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"

    # The navigation of the layout is one shared area, not part of every
    # screen: each of its links is offered once.
    screens = for e <- map["elements"], e["type"] == "screen", do: e["key"]
    refute "templates/fragments/layout.html" in screens
    assert length(screens) == 6

    nav_links =
      for e <- map["elements"],
          e["type"] == "ui_element",
          String.contains?(e["key"], " > link "),
          e["attributes"]["ui"]["label"] == "Find owners",
          do: e["key"]

    assert nav_links == [
             "templates/fragments/layout.html > layout > navigation main-navbar > link findOwners"
           ]

    includes = for l <- map["links"], l["type"] == "includes", do: l
    assert length(includes) == 6

    # Where the owner's data meets a human, and the chain from saving it.
    {0, impact, ""} =
      run(["query", "impact", "unit:io.sdmap.petclinic.owner.Owner", "--config", path])

    assert impact =~
             "\n## shown to users\n\n- carried by «web» GET /owners, input lastName (possible)\n"

    assert impact =~
             "- carried by «web» POST /owners/{}/edit, " <>
               "input firstName, lastName, telephone (possible)\n"

    assert impact =~
             "- shown by «field» First Name (screen Edit owner), edits firstName (possible)\n"

    assert impact =~
             "- shown by «page» Owner details, " <>
               "shows firstName, lastName, pets.name, telephone (possible)\n"

    [save] =
      for e <- map["elements"],
          e["type"] == "interaction",
          e["attributes"]["contract"]["address"] == "POST /owners/{}/edit",
          do: e["id"]

    {0, chain, ""} = run(["query", "chain", save, "--view", "code", "--config", path])
    assert chain =~ ~r/\Aoffers {2,}ui_element {2,}.* > button Update Owner {2,}/
    assert chain =~ ~r/\n    exposes {2,}function {2,}.*#processUpdateOwnerForm\(/
    assert chain =~ ~r/\ncarries {2,}unit {2,}io.sdmap.petclinic.owner.Owner {2,}Owner {2,}/
  end

  test "building twice gives byte-identical output", %{tmp_dir: dir} do
    config = setup_project(dir)
    {0, _, _} = run(["acquire", "--config", config])
    {0, _, _} = run(["build", "--config", config])
    first = tree(Path.join(dir, "sdmap"))
    {0, _, _} = run(["build", "--config", config])
    assert tree(Path.join(dir, "sdmap")) == first
  end

  # A new output that is rendered whole here does not say which of its files
  # name the snapshots (see `c:SdmapSdk.Output.update_sources/3`).
  test "reading an unchanged source again writes only the files that name its snapshot", %{
    tmp_dir: dir
  } do
    config = setup_project(dir)
    {0, _, _} = run(["run", "--config", config])
    outputs = fn -> for out <- ~w(map mermaid json), do: tree(Path.join(dir, "sdmap/" <> out)) end
    first = outputs.()
    files = for path <- Path.wildcard(Path.join(dir, "sdmap/{map,mermaid,json}/**/*")), do: path
    for path <- files, do: File.touch!(path, 0)

    later = fn -> ~U[2100-01-01 00:00:00Z] end
    {:ok, _} = SdmapCore.acquire(config, SdmapCli.plugins(), now: later)
    {0, _, _} = run(["build", "--config", config])

    written =
      for path <- files,
          File.regular?(path) and File.stat!(path, time: :posix).mtime != 0,
          do: Path.relative_to(path, Path.join(dir, "sdmap"))

    assert Enum.sort(written) == ["json/map.json", "map/uml/map.js", "mermaid/README.md"]
    second = outputs.()
    assert second != first
    File.rm_rf!(Path.join(dir, "sdmap/cache"))
    {0, _, _} = run(["build", "--config", config])
    assert outputs.() == second
  end

  test "a build from the map cache gives the same output as an analysis", %{tmp_dir: dir} do
    config = setup_project(dir)
    {0, _, _} = run(["acquire", "--config", config])
    {0, "", _} = run(["build", "--config", config])
    outputs = for out <- ~w(map mermaid json), do: tree(Path.join(dir, "sdmap/" <> out))

    {0, sequence, ""} =
      run([
        "diagram",
        "sequence",
        "GET /api/ping",
        "--config",
        config
      ])

    # Without the JAR in the snapshot, only the cache can give the same map.
    File.rm_rf!(Path.join(dir, "sdmap/snapshot/blobs"))
    assert {0, "", _} = run(["build", "--config", config])
    assert for(out <- ~w(map mermaid json), do: tree(Path.join(dir, "sdmap/" <> out))) == outputs

    assert {0, ^sequence, ""} =
             run([
               "diagram",
               "sequence",
               "GET /api/ping",
               "--config",
               config
             ])

    File.rm_rf!(Path.join(dir, "sdmap/cache"))
    assert {1, _, err} = run(["build", "--config", config])
    assert err =~ "error[corrupt_snapshot]"
  end

  test "clean removes the outputs, the cache and the snapshot, nothing else", %{
    tmp_dir: dir
  } do
    config = setup_project(dir)
    File.mkdir_p!(Path.join(dir, "sdmap/notes"))
    {0, _, _} = run(["run", "--config", config])

    assert {0, out, ""} = run(["clean", "--config", config])
    assert out == "removed sdmap/cache, sdmap/json, sdmap/map, sdmap/mermaid, sdmap/snapshot\n"
    assert File.ls!(Path.join(dir, "sdmap")) == ["notes"]
    assert File.exists?(Path.join(dir, "app.jar"))
    assert {0, "nothing to remove\n", ""} = run(["clean", "--config", config])

    File.rmdir!(Path.join(dir, "sdmap/notes"))
    {0, _, _} = run(["run", "--config", config])
    {0, _, ""} = run(["clean", "--config", config])
    refute File.exists?(Path.join(dir, "sdmap"))
    assert {2, _, err} = run(["clean", "--snapshot", "--config", config])
    assert err =~ "unknown option --snapshot"
  end

  test "clean keeps an output directory that SDMap did not create", %{tmp_dir: dir} do
    config = setup_project(dir)
    File.mkdir_p!(Path.join(dir, "sdmap/json"))
    File.write!(Path.join(dir, "sdmap/json/mine.txt"), "keep")
    assert {1, out, err} = run(["clean", "--config", config])
    assert out == "nothing to remove\n"
    assert err =~ "[not_removed]"
    assert File.read!(Path.join(dir, "sdmap/json/mine.txt")) == "keep"
  end

  @queries [
    ~w(entries),
    ~w(entries --view code),
    ~w(find owner --type unit --type component),
    ~w(find owner --type unit --type component --view code),
    ~w(find api --limit 3),
    ["show", "GET /api/ping"],
    ["show", "component:io.sdmap.sample.owner.OwnerService"],
    ~w(show io.sdmap.sample.owner.OwnerApi --view code),
    ["links", "GET /api/ping", "--direction", "in", "--depth", "3"],
    ~w(links unit:io.sdmap.sample.owner.OwnerService --direction both --depth 2 --view code),
    ~w[links io.sdmap.sample.owner.OwnerService#welcome(J)Ljava/lang/String; --direction in --depth 3 --view code],
    ~w(find welcome --type function --format json --view code),
    ~w(find welcome --type function --format json),
    ["entries", "--type", "scheduled_job", "--format", "json"],
    ~w(entries --technology java --limit 5),
    ~w(entries --technology java --exported --format json --limit 2),
    ["chain", "GET /owners/{id}"],
    ["chain", "GET /owners/{id}", "--verbose"],
    ["chain", "GET /owners/{id}", "--view", "code"],
    ["chain", "GET /api/owners", "--depth", "2", "--format", "json"],
    ~w(views),
    ~w(views --format json),
    ~w(complete owner),
    ~w(complete io.sdmap.sample.owner.o --limit 3),
    ~w(complete own --view code --format json),
    ~w(complete zzz)
  ]

  @queries_golden Path.expand("golden/sample-app.queries.txt", __DIR__)

  test "query answers from the map cache only, without analyzing", %{tmp_dir: dir} do
    config = setup_project(dir)
    {0, _, _} = run(["acquire", "--config", config])
    assert {2, "", err} = run(["query", "entries", "--config", config])
    assert err =~ "[no_map]"
    {0, _, _} = run(["build", "--config", config])

    assert {0, out, ""} = run(["query", "entries", "--config", config])
    assert out =~ "GET /owners/{id}"

    # The build put the names of the views into the cache, for the shell
    # completion of --view; they are those of query views.
    assert {0, out, ""} = run(["query", "views", "--config", config])
    names = for line <- String.split(out, "\n", trim: true), do: hd(String.split(line, ~r/ {2,}/))
    assert names == ["augmented", "code"]
    assert File.read!(Path.join(dir, "sdmap/cache/views.txt")) == "augmented\ncode\n"

    # Queries never read the snapshot.
    File.rm_rf!(Path.join(dir, "sdmap/snapshot/blobs"))

    actual =
      Enum.map_join(@queries, "\n", fn args ->
        assert {0, out, ""} =
                 run(["query" | args] ++ ["--config", config])

        "$ sdmap query " <> Enum.join(args, " ") <> "\n" <> mask_snapshots(out)
      end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@queries_golden, actual)

    assert actual == File.read!(@queries_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"

    # The build wrote the query index, which answered; without it, or with
    # it damaged, the queries read the map cache and answer the same.
    [store] = Path.wildcard(Path.join(dir, "sdmap/cache/index-*"))
    values = Path.join(store, "0/values.bin")
    File.write!(values, :binary.copy(<<0>>, byte_size(File.read!(values))))

    for args <- [~w(entries), ["show", "GET /api/ping"]] do
      assert {0, out, err} = run(["query" | args] ++ ["--config", config])
      assert err =~ "[invalid_cache]"
      block = "$ sdmap query " <> Enum.join(args, " ") <> "\n" <> mask_snapshots(out)
      assert String.contains?(actual <> "\n", block)
    end

    File.rm_rf!(store)

    without =
      Enum.map_join(@queries, "\n", fn args ->
        assert {0, out, ""} = run(["query" | args] ++ ["--config", config])
        "$ sdmap query " <> Enum.join(args, " ") <> "\n" <> mask_snapshots(out)
      end)

    assert without == actual
  end

  @library Path.expand("../../plugins/jar/test/fixtures/library/library.jar", __DIR__)

  test "query entries lists a library's Java API and says so", %{tmp_dir: dir} do
    config = setup_project(dir)
    File.cp!(@library, Path.join(dir, "app.jar"))
    {0, _, _} = run(["acquire", "--config", config])
    {0, _, _} = run(["build", "--config", config])
    args = ["--config", config]

    assert {0, out, err} = run(["query", "entries" | args])
    assert err =~ "[java_api]"
    assert out =~ "Greeter.greet(String)"
    assert length(String.split(out, "\n", trim: true)) == 17

    assert {0, out, _note} = run(["query", "entries", "--exported" | args])
    refute out =~ "Helper.help()"
    assert out =~ "Greeter.greet(String)"

    assert {0, "", ""} = run(["query", "entries", "--technology", "http" | args])
    assert {2, _, err} = run(["query", "find", "x", "--technology", "java" | args])
    assert err =~ "has no option --technology"

    # The diagrams of the Java API from the query index are those from the map.
    diagrams = fn ->
      for(
        entry <- ["Greeter.greet(String)", "nope"],
        view <- [[], ["--view", "code"]],
        structures <- [[], ["--structures"]],
        do: run(["diagram", "sequence", entry] ++ view ++ structures ++ args)
      ) ++
        for entry <- ["Greeter#greet", "Greeter", "nope"],
            do: run(["diagram", "structure", entry | args])
    end

    from_index = diagrams.()
    assert {0, "sequenceDiagram" <> _, _} = hd(from_index)
    dir |> Path.join("sdmap/cache/index-*") |> Path.wildcard() |> Enum.each(&File.rm_rf!/1)
    assert diagrams.() == from_index
  end

  @files Path.expand("../../plugins/jar/test/fixtures/file-app/file-app.jar", __DIR__)

  @neo4j Path.expand("../../plugins/jar/test/fixtures/neo4j-app/neo4j-app.jar", __DIR__)

  test "spring and neo4j describe a graph database together, each dataset once", %{
    tmp_dir: dir
  } do
    File.cp!(@neo4j, Path.join(dir, "app.jar"))

    source = %{
      "id" => "app",
      "type" => "jar",
      "mode" => "refreshed",
      "options" => %{"path" => "app.jar"}
    }

    config = Path.join(dir, "sdmap.json")
    File.write!(config, JSON.encode!(project_config("Neo4j", [source], [%{"type" => "jar"}])))
    assert {0, _, err} = run(["run", "--config", config])
    refute err =~ "error"
    map = JSON.decode!(File.read!(Path.join(dir, "sdmap/json/map.json")))
    assert SdmapSpec.validate(:map, map) == :ok

    status = Map.new(map["analyzers"], &{&1["type"], &1["status"]})
    assert {status["spring"], status["neo4j"]} == {"ran", "ran"}

    # `stars` is known from the driver's Cypher, the classes from Spring's.
    graphs = for %{"attributes" => %{"graph" => g}} = e <- map["elements"], do: {e["name"], g}
    assert length(graphs) == length(Enum.uniq_by(graphs, &elem(&1, 0)))
    graphs = Map.new(graphs)
    assert graphs["[:RATED]"]["properties"] == [%{"name" => "stars"}]
    assert "tagline" in Enum.map(graphs["(:Movie)"]["properties"], & &1["name"])
    assert graphs["(:Studio)"] == %{"kind" => "node"}
  end

  test "spring and java_io find files and resources together, each dataset once", %{
    tmp_dir: dir
  } do
    File.cp!(@files, Path.join(dir, "app.jar"))

    source = %{
      "id" => "app",
      "type" => "jar",
      "mode" => "refreshed",
      "options" => %{"path" => "app.jar"}
    }

    config = Path.join(dir, "sdmap.json")
    plain = project_config("Files", [source], [%{"type" => "jar"}])
    File.write!(config, JSON.encode!(Map.put(plain, "inferencers", [%{"type" => "match"}])))
    assert {0, _, _} = run(["run", "--config", config])

    map = JSON.decode!(File.read!(Path.join(dir, "sdmap/json/map.json")))
    status = Map.new(map["analyzers"], &{&1["type"], &1["status"]})
    assert status["spring"] == "ran"
    assert status["java_io"] == "ran"

    by_id = Map.new(map["elements"], &{&1["id"], &1})

    found =
      for l <- map["links"],
          l["type"] in ["reads", "writes", "reads_resource"],
          into: MapSet.new() do
        method = by_id[l["from"]]["key"] |> String.split("(") |> hd()
        {method, l["type"], by_id[l["to"]]["name"]}
      end

    catalog = "io.sdmap.files.catalog.Catalog#"
    # Spring's Resource, and the JDK, on the same file.
    assert {catalog <> "overrides", "reads", "/etc/catalog/overrides.json"} in found
    assert {catalog <> "localOverrides", "reads", "/etc/catalog/overrides.json"} in found
    # Resources in the classpath.
    assert {catalog <> "euroRates", "reads_resource", "rates/eur.csv"} in found
    assert {catalog <> "banner", "reads_resource", "banner.txt"} in found

    assert Enum.count(map["elements"], &(&1["name"] == "/etc/catalog/overrides.json")) == 1

    # A writes invoice files into a folder; the file inbound adapter of B
    # polls it, so the chain goes on from the written data to B's code.
    writer = "io.sdmap.files.exchange.InvoiceWriter#write(JLjava/lang/String;)V"
    assert {0, chain, ""} = run(["query", "chain", writer, "--config", config])
    assert [written, started] = String.split(chain, "\n", trim: true)
    assert written =~ ~r/^writes {2,}dataset {2,}.* {2,}\/exchange\/invoices\/ {2,}/
    assert started =~ ~r/^  handles {2,}.* {2,}InvoiceProcessor {2,}/

    # The inferencer match rates each matches link: the folder that A
    # writes and the one that B watches share their whole pattern.
    matches = Enum.count(map["links"], &(&1["type"] == "matches"))
    assert length(map["inferences"]) == matches

    rated =
      for i <- map["inferences"], into: %{} do
        {i["elements"] |> Enum.map(&{by_id[&1]["type"], by_id[&1]["name"]}) |> Enum.sort(),
         i["value"]}
      end

    assert rated[[{"dataset", "/exchange/invoices/"}, {"trigger", "/exchange/invoices/"}]] >= 70
  end

  @shop Path.expand("../../plugins/jar/test/fixtures/shop-app/shop-app.jar", __DIR__)

  test "query similar lists proven structures, then estimated ones", %{tmp_dir: dir} do
    File.cp!(@shop, Path.join(dir, "app.jar"))

    source = %{
      "id" => "app",
      "type" => "jar",
      "mode" => "refreshed",
      "options" => %{"path" => "app.jar"}
    }

    config = Path.join(dir, "sdmap.json")

    plain =
      project_config("Shop", [source], [
        %{"type" => "jar"},
        %{"type" => "jpa"},
        %{"type" => "flyway"}
      ])

    File.write!(config, JSON.encode!(Map.put(plain, "inferencers", [%{"type" => "similarity"}])))
    {0, _, warnings} = run(["run", "--config", config])
    for code <- ~w(sql url entity), do: assert(warnings =~ "[unresolved_#{code}]")
    assert warnings =~ "[unsupported_data_store]"
    args = ["--config", config]

    assert {0, out, ""} = run(["query", "similar", "PurchaseOrder" | args])

    assert [proven, first, second] = String.split(out, "\n", trim: true)
    assert proven =~ ~r/^proven {2,}maps {2,}dataset {2,}.*shop\.orders {2,}/

    assert first =~
             ~r/^~ 0\.60 {2,}schema_matching {2,}dataset {2,}.*shop\.order_audit {2,}.* {2,}fields id=id, note=note$/

    assert second =~ ~r/^~ 0\.52 {2,}schema_matching {2,}unit {2,}.*OrderAudit {2,}/

    assert {0, json, ""} = run(["query", "similar", "PurchaseOrder", "--format", "json" | args])
    doc = JSON.decode!(json)
    assert doc["query"] == %{"command" => "similar", "element" => "PurchaseOrder", "limit" => 50}
    assert [%{"estimate" => false, "proven" => "maps"}, estimate, _] = doc["results"]
    assert %{"estimate" => true, "value" => 60, "method" => "schema_matching"} = estimate
    assert {0, ^json, ""} = run(["query", "similar", "PurchaseOrder", "--format", "json" | args])

    assert {0, cut, ""} = run(["query", "similar", "PurchaseOrder", "--limit", "1" | args])
    assert cut =~ "# 3 results, showing 1"
    assert {2, _, err} = run(["query", "similar", "PurchaseOrder", "--view", "code" | args])
    assert err =~ "query similar has no option --view"

    assert proven =~ ~r/ {2,}fields customer=customer_name, id=id, status=status$/

    # The family of the order, as a matrix: a column per structure. The
    # catalog's payment table (id, status) joins it.
    assert {0, out, ""} = run(["query", "family", "PurchaseOrder" | args])
    assert [head | lines] = String.split(out, "\n", trim: true)
    assert head =~ ~r/^~ 0\.\d\d {2,}schema_matching {2,}family of 5 {2,}/
    assert length(for "  structure " <> _ <- lines, do: 1) == 5
    assert Enum.any?(lines, &(&1 =~ ~r/^  meaning( +id){6}$/))

    assert {0, json, ""} = run(["query", "family", "PurchaseOrder", "--format", "json" | args])

    assert [%{"elements" => [_, _, _, _, _], "attributes" => %{"meanings" => [_ | _]}}] =
             JSON.decode!(json)["results"]

    # Compare all: the order, then its table (proven), then the estimates.
    # The build warns of an HTTP request whose URL has no constant part, a MongoDB
    # repository, a repository whose entity maps to no table and a query of an
    # entity that a subclass names. None of it is a matter of this diagram.
    assert {0, table, ""} = run(["diagram", "structure", "PurchaseOrder", "--similar" | args])

    assert [
             "| PurchaseOrder (unit) | orders (dataset, proven: maps) | " <>
               "order_audit (dataset) ~ 0.60 | OrderAudit (unit) ~ 0.52 |",
             "| --- | --- | --- | --- |",
             "| id: Long | id: BIGSERIAL | id: BIGINT ~ 1.00 | id: Long ~ 1.00 |" | rest
           ] = String.split(table, "\n", trim: true)

    assert "| note: String |  | note: TEXT ~ 1.00 | note: String ~ 1.00 |" in rest
    assert "|  |  |  | order: PurchaseOrder |" in rest

    assert {2, _, err} =
             run(["diagram", "structure", "PurchaseOrder", "--similar", "--view", "code" | args])

    assert err =~ "takes no --view"
    assert {2, _, err} = run(["diagram", "sequence", "PurchaseOrder", "--similar" | args])
    assert err =~ "takes no --similar"
    assert {2, _, err} = run(["diagram", "structure", "shop", "--similar" | args])
    assert err =~ "no element"

    # Without inferencers, only the proven ones, and a note how to get estimates.
    File.write!(config, JSON.encode!(plain))
    {0, _, _} = run(["build", "--config", config])
    assert {0, out, err} = run(["query", "similar", "PurchaseOrder" | args])
    assert [_proven] = String.split(out, "\n", trim: true)
    assert err =~ "[no_inferencers]"
    assert {0, "", err} = run(["query", "family", "PurchaseOrder" | args])
    assert err =~ "[no_inferencers]"
    assert {0, table, err} = run(["diagram", "structure", "PurchaseOrder", "--similar" | args])
    assert table =~ "| orders (dataset, proven: maps)"
    assert err =~ "[no_inferencers]"
  end

  @grpc_fixtures Path.expand("../../plugins/jar/test/fixtures", __DIR__)

  test "query chain goes from gRPC clients of each framework to the service they call", %{
    tmp_dir: dir
  } do
    jars = [
      {"server", "spring-grpc-app/spring-grpc-app.jar"},
      {"plain", "grpc-clients/plain-client.jar"},
      {"spring", "grpc-clients/spring-client.jar"},
      {"devh", "grpc-clients/devh-client.jar"}
    ]

    sources =
      for {id, path} <- jars do
        File.cp!(Path.join(@grpc_fixtures, path), Path.join(dir, id <> ".jar"))

        %{
          "id" => id,
          "type" => "jar",
          "mode" => "refreshed",
          "options" => %{"path" => id <> ".jar"}
        }
      end

    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(project_config("gRPC chain", sources, nil) |> Map.delete("analyzers"))
    )

    {0, _, _} = run(["run", "--config", config])

    # Plain grpc-java (forTarget, forAddress), Spring gRPC (Spring Boot's
    # channel target, Spring gRPC 1.0's channel address, a channel named by
    # its address) and grpc-spring (a client's address, the GLOBAL address).
    clients = ~w(
      io.sdmap.clients.plain.TargetClient io.sdmap.clients.plain.AddressClient
      io.sdmap.clients.spring.ImportedClient io.sdmap.clients.spring.FactoryClient
      io.sdmap.clients.spring.DirectClient
      io.sdmap.clients.devh.NamedClient io.sdmap.clients.devh.GlobalClient
    )

    for client <- clients do
      returns = if client =~ "ImportedClient", do: "Object", else: "String"
      method = "#{client}#greet(Ljava/lang/String;)Ljava/lang/#{returns};"
      assert {0, out, _} = run(["query", "chain", method, "--depth", "2", "--config", config])

      assert out =~
               ~r/requests +operation +grpc greeter io\.sdmap\.greeter\.v1\.Greeter\/SayHello/,
             "#{client} requests no SayHello of the greeter:\n#{out}"

      # A channel named by its address is not read as a placeholder's key.
      refute out =~ "grpc ///"

      assert out =~ ~r/exposes +component +grpc io\.sdmap\.sgrpc\.GreeterEndpoint/,
             "#{client} does not reach the greeter's service:\n#{out}"
    end
  end

  test "query chain and sequence diagrams pass the interceptor of the channel a gRPC call goes through",
       %{
         tmp_dir: dir
       } do
    File.cp!(Path.join(@grpc_fixtures, "grpc-app/grpc-app.jar"), Path.join(dir, "app.jar"))

    source = %{
      "id" => "app",
      "type" => "jar",
      "mode" => "refreshed",
      "options" => %{"path" => "app.jar"}
    }

    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(project_config("gRPC client", [source], nil) |> Map.delete("analyzers"))
    )

    {0, _, _} = run(["run", "--config", config])
    method = "io.sdmap.grpc.app.OrderClient#find(Ljava/lang/String;)Ljava/lang/String;"
    args = ["query", "chain", method, "--depth", "1", "--view", "code", "--config", config]
    assert {0, out, _} = run(args)

    # TracingInterceptor wraps the channel that OrderClient builds.
    [intercepts, requests] =
      out
      |> String.split("\n")
      |> Enum.filter(&(&1 =~ ~r/^(intercepts|requests) {2,}/))

    assert intercepts =~ "io.sdmap.grpc.app.TracingInterceptor#interceptCall"
    assert requests =~ "grpc orders.shop.svc shop.orders.v1.OrderService/GetOrder"

    # In the sequence diagram the interceptor goes round the request.
    diagram = ["diagram", "sequence", method, "--view", "code"]
    assert {0, text, _} = run(diagram ++ ["--config", config])

    assert text =~
             ~r/rect .*\n  Note over p1,p3: TracingInterceptor.interceptCall #40;possible#41;\n  p1->>p2: «aspect» interceptCall/

    assert text =~
             "  p1->>p3: OrderService/GetOrder\n  Note right of p3: no provider in the map\n  end"

    # The same from the map as from the query index.
    dir |> Path.join("sdmap/cache/index-*") |> Path.wildcard() |> Enum.each(&File.rm_rf!/1)
    assert {0, ^text, _} = run(diagram ++ ["--config", config])
  end

  @http_clients Path.expand(
                  "../../plugins/jar/test/fixtures/http-clients-app/http-clients-app.jar",
                  __DIR__
                )

  test "query chain and sequence diagrams pass the interceptors of the HTTP client a call is made on",
       %{tmp_dir: dir} do
    File.cp!(@http_clients, Path.join(dir, "app.jar"))

    source = %{
      "id" => "app",
      "type" => "jar",
      "mode" => "refreshed",
      "options" => %{"path" => "app.jar"}
    }

    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(project_config("HTTP clients", [source], nil) |> Map.delete("analyzers"))
    )

    {0, _, _} = run(["run", "--config", config])
    method = "io.sdmap.clients.PaymentService#pay(Ljava/lang/String;)Ljava/lang/String;"
    args = ["query", "chain", method, "--depth", "1", "--view", "code", "--config", config]
    assert {0, out, _} = run(args)

    # The audit client runs TracingInterceptor, then AuthInterceptor; the
    # payment client only AuthInterceptor. Both are built with the
    # RestTemplateBuilder, so the customizer's TimingInterceptor runs last.
    # The code charges first and writes the audit event after it.
    steps =
      for line <- String.split(out, "\n"),
          [type, _, key | _] <- [String.split(line, ~r/ {2,}/)],
          type in ["intercepts", "requests"],
          do: {type, key |> String.split("#") |> hd()}

    assert steps == [
             {"intercepts", "io.sdmap.clients.AuthInterceptor"},
             {"intercepts", "io.sdmap.clients.TimingInterceptor"},
             {"requests", "http payments POST /charges"},
             {"intercepts", "io.sdmap.clients.TracingInterceptor"},
             {"intercepts", "io.sdmap.clients.AuthInterceptor"},
             {"intercepts", "io.sdmap.clients.TimingInterceptor"},
             {"requests", "http audit POST /events"}
           ]

    diagram = ["diagram", "sequence", method, "--view", "code", "--config", config]
    assert {0, text, _} = run(diagram)

    assert text =~ "  Note over p1,p4: AuthInterceptor.intercept\n  p1->>p2: «aspect» intercept"
    assert text =~ "  Note over p1,p4: TimingInterceptor.intercept\n  p1->>p3: «aspect» intercept"
    assert text =~ "  p1->>p4: POST /charges\n"

    assert text =~
             "  Note over p1,p6: TracingInterceptor.intercept\n  p1->>p5: «aspect» intercept"

    assert text =~ "  Note over p1,p6: AuthInterceptor.intercept\n  p1->>p2: «aspect» intercept"
    assert text =~ "  Note over p1,p6: TimingInterceptor.intercept\n  p1->>p3: «aspect» intercept"
    assert text =~ "  p1->>p6: POST /events\n"

    # A Feign client runs the global CorrelationInterceptor, then the
    # lambda of its own configuration, then the interceptors named in
    # application.properties, before each request.
    report = "io.sdmap.clients.feign.StockReport#report()Ljava/lang/String;"
    args = ["query", "chain", report, "--depth", "2", "--view", "code", "--config", config]
    assert {0, out, _} = run(args)

    steps =
      for line <- String.split(out, "\n"),
          [type, _, key | _] <- [line |> String.trim_leading() |> String.split(~r/ {2,}/)],
          type in ["intercepts", "requests"],
          do: {type, key}

    assert steps == [
             {"intercepts",
              "io.sdmap.clients.feign.CorrelationInterceptor#apply(Lfeign/RequestTemplate;)V"},
             {"intercepts",
              "io.sdmap.clients.feign.InventoryFeignConfig#inventoryKey()Lfeign/RequestInterceptor;"},
             {"intercepts",
              "io.sdmap.clients.feign.TenantInterceptor#apply(Lfeign/RequestTemplate;)V"},
             {"requests", "http inventory GET /stock"},
             {"intercepts",
              "io.sdmap.clients.feign.CorrelationInterceptor#apply(Lfeign/RequestTemplate;)V"},
             {"intercepts",
              "io.sdmap.clients.feign.TenantInterceptor#apply(Lfeign/RequestTemplate;)V"},
             {"intercepts",
              "io.sdmap.clients.feign.PricingKeyInterceptor#apply(Lfeign/RequestTemplate;)V"},
             {"requests", "http pricing GET /prices"}
           ]

    # The call of the interface is a plain message; the interceptors stand
    # at the request below it, not at the call. The interface's request is the
    # call's own, so it shows at depth 1.
    diagram = [
      "diagram",
      "sequence",
      report,
      "--depth",
      "1",
      "--view",
      "code",
      "--config",
      config
    ]

    assert {0, text, _} = run(diagram)

    assert text =~
             ~r/  p1->>p2: stock.*\n  p2->>p3: «aspect» apply.*\n  p2->>p4: «aspect» inventoryKey/

    assert text =~ ~r/  p2->>p5: «aspect» apply.*\n  p2->>p6: GET/
    assert text =~ ~r/  p7->>p3: «aspect» apply.*\n  p7->>p5: .*\n  p7->>p8: .*\n  p7->>p9: GET/
    refute text =~ "no implementation in the map"
  end

  @events Path.expand("../../plugins/jar/test/fixtures/events-app/events-app.jar", __DIR__)

  test "queries show a listener with a condition as possible", %{tmp_dir: dir} do
    File.cp!(@events, Path.join(dir, "app.jar"))

    source = %{
      "id" => "app",
      "type" => "jar",
      "mode" => "refreshed",
      "options" => %{"path" => "app.jar"}
    }

    config = Path.join(dir, "sdmap.json")
    project = project_config("Events", [source], nil) |> Map.delete("analyzers")
    File.write!(config, JSON.encode!(project))
    {0, _, _} = run(["run", "--config", config])

    # Five methods hear a cancelled order, one under a condition.
    for view <- ["augmented", "code"] do
      event = "spring_event io.sdmap:events-app io.sdmap.events.order.OrderCancelled"

      assert {0, out, _} =
               run(["query", "chain", event, "--view", view, "--config", config])

      heard = out |> String.split("\n") |> Enum.filter(&String.starts_with?(&1, "listens"))
      assert [under] = Enum.filter(heard, &(&1 =~ "(possible)"))
      assert under =~ "cancelled()"
      assert length(heard) == 5
    end
  end

  @messaging Path.expand(
               "../../plugins/jar/test/fixtures/messaging-app/messaging-app.jar",
               __DIR__
             )

  test "query chain and sequence diagrams pass the interceptors of Kafka templates and listener factories",
       %{tmp_dir: dir} do
    File.cp!(@messaging, Path.join(dir, "app.jar"))

    source = %{
      "id" => "app",
      "type" => "jar",
      "mode" => "refreshed",
      "options" => %{"path" => "app.jar"}
    }

    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(project_config("Messaging", [source], nil) |> Map.delete("analyzers"))
    )

    {0, _, _} = run(["run", "--config", config])
    method = "io.sdmap.messaging.AuditPublisher#audit(Ljava/lang/String;)V"
    args = ["query", "chain", method, "--depth", "3", "--view", "code", "--config", config]
    assert {0, out, _} = run(args)

    # The template runs its own interceptor, then its producer factory's;
    # the listener's factory its record interceptor.
    steps =
      for line <- String.split(out, "\n"),
          [type, _, key | _] <- [line |> String.trim_leading() |> String.split(~r/ {2,}/)],
          type in ["intercepts", "publishes", "listens"],
          do: {type, key |> String.split("#") |> hd()}

    assert steps == [
             {"intercepts", "io.sdmap.messaging.SigningProducerInterceptor"},
             {"intercepts", "io.sdmap.messaging.TracingProducerInterceptor"},
             {"publishes", "kafka kafka audit"},
             {"intercepts", "io.sdmap.messaging.AuditRecordInterceptor"},
             {"listens", "io.sdmap.messaging.Listeners"}
           ]

    diagram = [
      "diagram",
      "sequence",
      method,
      "--depth",
      "3",
      "--view",
      "code",
      "--config",
      config
    ]

    assert {0, text, _} = run(diagram)

    assert text =~
             ~r/  p1->>p2: «aspect» onSend.*\n  p1->>p3: «aspect» onSend.*\n  p1-\)p4: audit\n/

    assert text =~ ~r/  p4->>p5: «aspect» intercept.*\n  p4-\)p6: onAudit/
  end

  # The snapshot id depends on the time of acquire.
  defp mask_snapshots(out),
    do: Regex.replace(~r/"snapshot":"[0-9a-f]{64}"/, out, ~s|"snapshot":"(masked)"|)

  test "query reports usage errors and references that name no single element", %{
    tmp_dir: dir
  } do
    config = setup_project(dir)
    {0, _, _} = run(["run", "--config", config])
    q = &run(["query" | &1] ++ ["--config", config])

    assert {2, _, err} = run(["query"])
    assert err =~ "query needs one of: find, show, links, entries, chain"
    assert {2, _, err} = q.(["chain", "x", "--depth", "21"])
    assert err =~ "--depth must be from 1 to 20"
    assert {2, _, err} = q.(["chain", "x", "--direction", "in"])
    assert err =~ "query chain has no option --direction"
    assert {2, _, err} = q.(["show"])
    assert err =~ "query show needs exactly one ELEMENT"
    assert {2, _, err} = q.(["show", "x", "--limit", "3"])
    assert err =~ "query show has no option --limit"
    assert {2, _, err} = q.(["links", "x", "--depth", "6"])
    assert err =~ "--depth must be from 1 to 5"
    assert {2, _, err} = q.(["find", "x", "--format", "xml"])
    assert err =~ "--format must be one of text, json"

    assert {2, _, err} =
             run(["query", "entries", "--max-visibility", "internal", "--config", config])

    assert err =~ "unknown or invalid option --max-visibility"

    assert {2, "", err} = q.(["show", "nothing like this"])
    assert err =~ "[unknown_element]"

    # A class and the bean that represents it share the key; each view
    # has only one of them.
    assert {0, out, ""} = q.(["show", "io.sdmap.sample.owner.OwnerApi"])
    assert out =~ ~r/^type +component$/m
    assert {0, out, ""} = q.(["show", "io.sdmap.sample.owner.OwnerApi", "--view", "code"])
    assert out =~ ~r/^type +unit$/m

    assert {2, _, err} = q.(["entries", "--view", "nope"])
    assert err =~ "--view must be one of augmented, code"

    assert {2, "", err} = q.(["views", "code"])
    assert err =~ "query views takes no arguments"
    assert {2, "", err} = q.(["views", "--view", "code"])
    assert err =~ "query views has no option --view"
  end

  test "query text cannot change the terminal or the line format" do
    assert SdmapCli.Query.text("a\e[31mred\tb\nc\u0085d\u2028e\u007f") ==
             "a\\u{1B}[31mred\\u{9}b\\u{A}c\\u{85}d\\u{2028}e\\u{7F}"

    long = String.duplicate("é", 250)
    assert SdmapCli.Query.text(long) == String.duplicate("é", 200) <> "…"
  end

  test "run acquires and builds the sample app in one go", %{tmp_dir: dir} do
    config = setup_project(dir)
    assert {0, "", err} = run(["run", "--config", config])
    assert err =~ ~r/^    Acquired 1 source in /
    assert err =~ ~r/^       Built map Sample app, /m
    assert err =~ ~r/\n\n    Finished in \d+\.\d s\n$/
    assert map_lines(dir) == File.read!(@golden)
  end

  test "run builds exactly what a separate build builds", %{tmp_dir: dir} do
    config = setup_project(dir)
    {0, _, _} = run(["run", "--config", config])
    first = tree(Path.join(dir, "sdmap/map"))
    {0, _, _} = run(["build", "--config", config])
    assert tree(Path.join(dir, "sdmap/map")) == first
  end

  test "run still builds when a source fails, and exits with 1", %{tmp_dir: dir} do
    config = setup_project(dir)
    {0, _, _} = run(["run", "--config", config])
    File.rm_rf!(Path.join(dir, "sdmap/map"))

    # The source fails now and keeps its previous snapshot entry.
    config = setup_project(dir, "pinned", "sha256:" <> String.duplicate("0", 64))
    assert {1, "", err} = run(["run", "--config", config])
    assert err =~ ~r/^error\[revision_mismatch\] .*\n  .*source "app"/m
    assert err =~ ~r/^    Acquired 0 of 1 source in \d+\.\d s; app kept from the last snapshot$/m
    assert err =~ ~r/^       Built map Sample app, /m
    assert err =~ ~r/^    Finished in \d+\.\d s, 1 error; the map uses an old snapshot of app$/m
    assert File.exists?(Path.join(dir, "sdmap/map/index.html"))
  end

  test "run does not build when acquire does nothing", %{tmp_dir: dir} do
    assert {2, "", err} = run(["run", "--config", Path.join(dir, "missing.json")])
    assert err =~ "[unreadable_config]"
    refute File.exists?(Path.join(dir, "sdmap"))
  end

  test "a pinned revision that does not match is an error of that source", %{tmp_dir: dir} do
    config = setup_project(dir, "pinned", "sha256:" <> String.duplicate("0", 64))
    assert {1, _out, err} = run(["acquire", "--config", config])
    assert err =~ "error[revision_mismatch] the JAR does not match the pinned revision"
    assert err =~ "[revision_mismatch]"
  end

  test "usage errors, a missing configuration and a missing snapshot exit with 2", %{tmp_dir: dir} do
    assert {2, _, err} = run(["frobnicate"])
    assert err =~ "unknown command"
    assert {2, _, err} = run(["build", "--nope"])
    assert err =~ "unknown option --nope"
    assert {2, _, err} = run(["build", "--config", Path.join(dir, "missing.json")])
    assert err =~ "[unreadable_config]"
    config = setup_project(dir)
    assert {2, _, err} = run(["build", "--config", config])
    assert err =~ "[missing_snapshot]"
  end

  @find_by_id_structure """
  classDiagram
    direction TB
    class s0["findById"] {
      <<parameters>>
      id : long
      #8594; result : Optional#60;Owner#62;
    }
    class s1["Owner"] {
      <<record>>
      -id : long
      -name : String
      -status : Owner.Status
    }
    class s2["Owner.Status"] {
      <<enumeration>>
      ACTIVE
      ARCHIVED
    }
    s0 --> "0..1" s1 : result
    s1 --> "1" s2 : status
  """

  test "diagram sequence prints the sequence of an entry point, offline", %{tmp_dir: dir} do
    config = setup_project(dir)
    assert {0, "", _} = run(["acquire", "--config", config])

    # In the default view, the beans and the contracts they use.
    assert {0, abstract, ""} =
             run(["diagram", "sequence", "GET /owners/{id}", "--config", config])

    assert abstract == """
           sequenceDiagram
             actor p0 as Caller
             participant p1 as OwnerController
             p0->>p1: GET /owners/#123;id#125;
             Note over p1: OwnerService.welcome#40;id: long#41;: String
             Note over p0: 1 note of the analysis, show it with sdmap query chain --verbose
           """

    assert {2, "", "error: --view must be one of augmented, code\n"} =
             run(["diagram", "sequence", "GET /owners/{id}", "--view", "x", "--config", config])

    # In the code view, every call.
    args = ["diagram", "sequence", "GET /owners/{id}", "--view", "code", "--config", config]

    assert {0, shallow, ""} = run(args)
    assert shallow =~ "sequenceDiagram\n"
    assert shallow =~ "  p1->>p2: welcome#40;id: long#41;: String\n"
    refute shallow =~ "findById"

    assert {0, deep, ""} = run(args ++ ["--depth", "2"])
    assert deep =~ "  p2->>p3: findById#40;id: long#41;: Optional#60;Owner#62;\n"

    # The same text as the mermaid output at that depth, and again on a second run.
    assert {0, ^deep, ""} = run(args ++ ["--depth", "2"])

    # A method by its key, called by "Caller".
    key = "io.sdmap.sample.owner.OwnerService#welcome(J)Ljava/lang/String;"

    assert {0, out, ""} =
             run(["diagram", "sequence", key, "--view", "code", "--config", config])

    assert out =~ "participant p0 as Caller\n"

    # Unknown entries list the entry points.
    assert {2, "", err} =
             run([
               "diagram",
               "sequence",
               "nope",
               "--config",
               config
             ])

    # The first entries as `query entries` lists them, from the index and
    # from the map alike.
    assert err =~
             "error: no entry point and no method \"nope\" in the map [unknown_element]\n" <>
               "entry points:\n" <>
               "  GET /api/owners\n  GET /api/ping\n  GET /owners/{id}\n" <>
               "  POST /api/owners/archive\n  CleanupJob.run\n"

    assert {2, "", ^err} = from_map("sequence", "nope", config)

    # With --structures, Markdown: the sequence, then each data structure once.
    assert {0, markdown, ""} = run(args ++ ["--depth", "3", "--structures"])
    assert {0, sequence, ""} = run(args ++ ["--depth", "3"])

    assert markdown ==
             "# `GET /owners/{id}`: sequence, 3 levels deep\n\n```mermaid\n" <>
               sequence <>
               "```\n\n## Structure: `OwnerRepository.findById(id: long): Optional<Owner>`\n\n" <>
               "```mermaid\n" <> @find_by_id_structure <> "```\n"

    # In the default view, the structures of the methods of the chain.
    assert {0, markdown, ""} =
             run(["diagram", "sequence", "GET /owners/{id}", "--structures", "--config", config])

    assert markdown =~ "# `GET /owners/{id}`: sequence\n\n```mermaid\nsequenceDiagram\n"

    # One structure on its own.
    assert {0, structure, ""} =
             run(["diagram", "structure", "OwnerRepository#findById", "--config", config])

    assert structure == @find_by_id_structure

    # The same by key; a class on its own; errors.
    find_key = "io.sdmap.sample.owner.OwnerRepository#findById(J)Ljava/util/Optional;"
    assert {0, ^structure, ""} = run(["diagram", "structure", find_key, "--config", config])

    assert {0, owner, ""} = run(["diagram", "structure", "Owner", "--config", config])
    assert owner =~ ~s(classDiagram\n  direction TB\n  class s0["Owner"] {\n    <<record>>\n)

    # A bean has the fields of its class, from the index and from the map alike.
    assert {0, service, ""} = run(["diagram", "structure", "OwnerService", "--config", config])
    assert service =~ ~s(class s0["OwnerService"] {\n    -repository : OwnerRepository\n)
    assert service =~ ~s(  s0 --> "1" s1 : repository\n  s1 --> "0..*" s2 : owners\n)

    assert {0, ^service, ""} = from_map("structure", "OwnerService", config)

    assert {2, "", "error: no method, class or data type \"nope\" in the map [unknown_element]\n"} =
             run(["diagram", "structure", "nope", "--config", config])

    assert {2, "", err} =
             run(["diagram", "structure", "OwnerService#welcome", "--config", config])

    assert err == "error: \"OwnerService#welcome\" takes and gives no class of the map\n"

    # Usage errors.
    for bad <- [
          ["diagram"],
          ["diagram", "class", "x"],
          ["diagram", "sequence"],
          ["diagram", "sequence", "a", "b"],
          ["diagram", "sequence", "x", "--depth", "0"],
          ["diagram", "sequence", "x", "--depth", "21"],
          ["diagram", "sequence", "x", "--depth", "two"],
          ["diagram", "sequence", "x", "--nope"],
          ["diagram", "structure"],
          ["diagram", "structure", "x", "--depth", "2"],
          ["diagram", "structure", "x", "--structures"]
        ] do
      assert {2, "", err} = run(bad ++ ["--config", config])
      assert err =~ "error: ", inspect(bad)
    end

    assert {2, "", err} = run(args ++ ["--max-visibility", "internal"])
    assert err =~ "unknown or invalid option --max-visibility"

    # No outputs are written.
    refute File.exists?(Path.join(dir, "sdmap/map"))
  end

  test "diagnose map checks its usage, the map and the browser", %{tmp_dir: dir} do
    config = setup_project(dir)

    for bad <- [
          ["diagnose"],
          ["diagnose", "maps"],
          ["diagnose", "map", "extra"],
          ["diagnose", "map", "--steps", "0"],
          ["diagnose", "map", "--steps", "1001"],
          ["diagnose", "map", "--slowdown", "0"],
          ["diagnose", "map", "--slowdown", "21"],
          ["diagnose", "map", "--seed", "0"],
          ["diagnose", "map", "--seed", "x"],
          ["diagnose", "map", "--nope"]
        ] do
      assert {2, "", err} = run(bad ++ ["--config", config])
      assert err =~ "error: ", inspect(bad)
    end

    assert {2, "", err} = run(["diagnose", "map", "--config", config])
    assert err == "error: the web map has not been built yet (no index.html)\n"

    assert {0, "", _} = run(["run", "--config", config])
    missing = Path.join(dir, "no-browser")

    assert {2, "", err} = run(["diagnose", "map", "--config", config, "--browser", missing])
    assert err =~ "no Chromium, Chrome or Edge found"
    refute err =~ dir

    assert {2, "", err} =
             run(["diagnose", "map", "--config", config, "--output", "sdmap/other"])

    assert err =~ "no webmap output with that --output path"
  end

  # The report must not quote the map: no names, keys or paths of it.
  # The fuzzer drives a real browser in real time (pauses of 100 to 500 ms
  # between steps), which takes about 20 s on a laptop and 35 to 50 s on a
  # CI runner: close to ExUnit's default of 60 s, so it gets its own budget.
  @tag :browser
  @tag timeout: 180_000
  test "diagnose map fuzzes the web map and prints only numbers", %{tmp_dir: dir} do
    config = setup_project(dir)
    assert {0, "", _} = run(["run", "--config", config])

    args = ["diagnose", "map", "--config", config, "--seed", "3", "--seed", "8", "--steps", "6"]
    assert {0, out, ""} = run(args ++ ["--slowdown", "1", "--output", "sdmap/map"])

    assert out =~
             ~r/^sdmap diagnose map: \S+( \(without sandbox\))?, CPU slowdown 1, 6 steps per seed\n/

    assert out =~
             ~r/\nseed 3: \d+ frames, \d+ redraws, slower than 20 ms: \d+, 34 ms: \d+, .*page errors: 0\n/

    assert out =~ ~r/\nseed 8: \d+ frames/

    for word <- ["Owner", "owner", "sdm.sample", "Sample", "CleanupJob", "sdmap/map", dir] do
      refute out =~ word, "the report quotes #{inspect(word)}"
    end

    # Every line is one of the known shapes, made of numbers and step names.
    line =
      ~r/^(sdmap diagnose map: \S+( \(without sandbox\))?, CPU slowdown \d+, \d+ steps per seed|map: \d+ search entries|frame times depend on the machine: compare runs on the same machine, not absolute values|seed \d+: \d+ frames, \d+ redraws, slower than 20 ms: \d+, 34 ms: \d+, 50 ms: \d+, 100 ms: \d+, slowest \d+ ms, page errors: \d+| +\d+ ms  (wheel in|wheel out|pinch|pan|jump|fit|start) +zoom +-?\d+\.\d doublings over Fit, boxes \d+, edges \d+, diagrams \d+, loading \d+|)$/

    for l <- String.split(out, "\n"), do: assert(l =~ line, "unexpected line: " <> l)

    # The temporary browser profile is gone.
    assert Path.wildcard(Path.join(System.tmp_dir!(), "sdmap-diagnose-#{System.pid()}-*")) == []
  end

  test "version and help" do
    assert {0, out, ""} = run(["version"])
    assert out =~ "specification 0.1.0"
    assert {0, out, ""} = run(["help"])
    assert out =~ "Usage:"
    assert {0, ^out, ""} = run([])
  end

  test "update does nothing and points to the shell function, whatever follows" do
    for args <- [["update"], ["update", "-v", "--", "--no-cache"], ["--verbose", "update", "x"]] do
      assert {2, "", err} = run(args)
      assert err =~ "sdmap update does nothing in this installation"
      assert err =~ "cli/shell/sdmap.sh"
    end
  end

  # Waits until the server of the configuration has loaded its map.
  defp await_server(config, tries \\ 200) do
    case run(["server", "status", "--config", config]) do
      {0, out, ""} when tries > 0 ->
        if out =~ "state     loading", do: await_later(config, tries), else: out

      {_, _, _} when tries > 0 ->
        await_later(config, tries)
    end
  end

  defp await_later(config, tries) do
    Process.sleep(50)
    await_server(config, tries - 1)
  end

  test "the server answers queries and diagrams like sdmap without it", %{tmp_dir: dir} do
    config = setup_project(dir)
    {0, _, _} = run(["acquire", "--config", config])
    {0, _, _} = run(["build", "--config", config])

    asked =
      for(args <- @queries, do: ["query" | args]) ++
        [
          ["query", "entries"],
          ["query", "show", "nope"],
          ["query", "chain", "GET /owners/{id}", "--verbose"],
          ["diagram", "sequence", "GET /owners/{id}"],
          ["diagram", "sequence", "GET /owners/{id}", "--view", "code", "--depth", "2"],
          ["diagram", "sequence", "nope", "--depth", "3"],
          ["diagram", "sequence", "GET /owners/{id}", "--structures"],
          [
            "diagram",
            "sequence",
            "GET /owners/{id}",
            "--view",
            "code",
            "--depth",
            "3",
            "--structures"
          ],
          ["diagram", "structure", "OwnerRepository#findById"],
          ["diagram", "structure", "OwnerRepository#findById(long)"],
          ["diagram", "structure", "Owner"],
          ["diagram", "structure", "OwnerService#welcome"],
          ["diagram", "structure", "nope"],
          ["diagram", "sequence", "nope", "--view", "code"]
        ]

    answers = fn -> for args <- asked, do: run(args ++ ["--config", config]) end
    without = answers.()

    assert {3, "server: not running\n", ""} =
             run(["server", "status", "--config", config])

    level = Logger.level()

    server =
      Task.async(fn ->
        ExUnit.CaptureLog.capture_log(fn ->
          send(self(), {:code, SdmapCli.run(["server", "serve", "--config", config])})
        end)

        receive do: ({:code, code} -> code)
      end)

    try do
      assert await_server(config) =~
               ~r/\Astate     ready\n.*\nmaps\n  NAME +STATE +ELEMENTS +LINKS +STALE +LOADED\n  Sample app +ready +\d+ +\d+ +no +\d+ ms from the query index\n\z/s

      assert answers.() == without

      # So does the shell function's client, which needs no BEAM.
      for {args, answer} <- Enum.zip(asked, without) do
        assert shell_served(dir, args) == answer, inspect(args)
      end

      # Commands the server does not answer are left to the container.
      assert shell_served(dir, ["version"]) == {125, "", ""}

      # The completion asks the server for elements, without starting sdmap.
      assert shell_complete(dir, "sdmap query impact ownerserv") ==
               ["OwnerService", "OwnerService.all\\(\\)", "OwnerService.welcome\\(long\\)"]

      assert shell_complete(dir, "sdmap diagram sequence 'OwnerService.w") ==
               ["'OwnerService.welcome(long)"]

      # The server answered them all.
      status = await_server(config)
      [_, requests] = Regex.run(~r/requests  (\d+)/, status)
      assert String.to_integer(requests) >= length(asked)

      # A second server for the same configuration is refused.
      assert {2, "", err} = run(["server", "serve", "--config", config])
      assert err =~ "already running"

      # A new name does not change the map, only its head: no stale answer.
      json = config |> File.read!() |> JSON.decode!() |> Map.put("name", "Renamed")
      File.write!(config, JSON.encode!(json))
      entries = ["query", "entries", "--format", "json"]
      assert {0, out, ""} = run(entries ++ ["--config", config])
      assert out =~ ~s("map":"Renamed")
      assert out =~ ~s("results":[{)

      # After a change of the analysis, answers come from the loaded map,
      # marked stale, until the new map is built: with the source renamed,
      # its elements name the new source.
      json = put_in(json, ["sources", Access.at(0), "id"], "main")
      File.write!(config, JSON.encode!(json))

      assert {0, out, err} = run(entries ++ ["--config", config])
      assert err =~ "[stale_map]"
      assert out =~ ~s("stale":true)
      assert out =~ ~s("results":[{)
      assert out =~ ~s("source":"app")

      {0, _, _} = run(["run", "--config", config])
      assert {0, out, ""} = wait_for_fresh(entries ++ ["--config", config])
      assert out =~ ~s("source":"main")
      refute out =~ ~s("source":"app")
      refute out =~ "stale"

      # The server answers from the index it read into memory; damage to
      # its files does not reach the answers.
      damage = fn ->
        [values] = Path.wildcard(Path.join(dir, "sdmap/cache/index-*/0/values.bin"))
        File.write!(values, :binary.copy(<<0>>, File.stat!(values).size))
      end

      damage.()
      assert {0, ^out, ""} = run(entries ++ ["--config", config])

      # A damaged query index that the server loads: the answer comes
      # without the server, which says why.
      File.write!(config, JSON.encode!(put_in(json, ["sources", Access.at(0), "id"], "app")))
      {0, _, _} = run(["run", "--config", config])
      damage.()
      assert {0, damaged, err} = wait_for_fresh(entries ++ ["--config", config])
      assert err =~ "[invalid_cache]"
      assert damaged =~ ~s("source":"app")
    after
      assert {0, "server: stopping\n", ""} = run(["server", "stop", "--config", config])
      assert Task.await(server) == 0
      Logger.configure(level: level)
    end

    assert {3, _, _} = run(["server", "status", "--config", config])
    refute File.exists?(Path.join(dir, "sdmap/cache/server.state"))
  end

  # Runs `sdmap server serve` in a task, looking at its state file often.
  defp serve(config) do
    Task.async(fn ->
      ExUnit.CaptureLog.capture_log(fn ->
        opts = [config: config, check_interval: 20]
        send(self(), {:code, SdmapCli.Server.run("serve", opts, SdmapCli.plugins())})
      end)

      receive do: ({:code, code} -> code)
    end)
  end

  # A release whose bin/sdmap runs the command line with the code under test.
  defp fake_release(dir) do
    root = Path.join(dir, "release")
    sdmap = Path.join(root, "bin/sdmap")
    File.mkdir_p!(Path.dirname(sdmap))
    ebin = Path.expand("../../*/ebin", Application.app_dir(:sdmap_cli, "ebin"))

    File.write!(sdmap, """
    #!/bin/sh
    exec '#{System.find_executable("elixir")}' -pa '#{ebin}' -e 'SdmapCli.main(System.argv())' -- "$@"
    """)

    File.chmod!(sdmap, 0o755)
    System.put_env("RELEASE_ROOT", root)
    on_exit(fn -> System.delete_env("RELEASE_ROOT") end)
    sdmap
  end

  defp state(path) do
    for line <- path |> File.read!() |> String.split("\n", trim: true),
        [k, v] = String.split(line, "=", parts: 2),
        into: %{},
        do: {k, v}
  end

  # Makes the running server one of other code; `code` is its new line. The
  # server stops if it ever reads the file without its token, so the file is
  # swapped as a whole.
  defp other_code(state, code) do
    new = state <> ".new"
    File.write!(new, String.replace(File.read!(state), ~r/^code=.*\n/m, code))
    File.rename!(new, state)
  end

  test "a build replaces a server that runs other code", %{tmp_dir: dir} do
    config = setup_project(dir)
    {0, _, _} = run(["run", "--config", config])
    query = ["query", "entries", "--config", config]
    without = run(query)
    state = Path.join(dir, "sdmap/cache/server.state")
    level = Logger.level()
    release = fake_release(dir)

    try do
      # The same code: the server goes on.
      server = serve(config)
      assert await_server(config) =~ "state     ready"
      first = state(state)
      assert first["code"] =~ ~r/^[0-9a-f]{64}$/
      {0, _, err} = run(["build", "--config", config])
      refute err =~ "the server"
      assert state(state) == first

      # Other code: a new one follows, with the options of the old one.
      other_code(state, "code=other\nidle_timeout=7\nmax_memory=4000\n")
      {0, _, err} = run(["build", "--config", config])
      assert err =~ "note: the server now runs this version of SDMap\n"
      assert Task.await(server) == 0
      second = state(state)
      assert second["token"] != first["token"]
      assert %{"idle_timeout" => "7", "max_memory" => "4000"} = second
      assert second["code"] == first["code"]
      assert run(query) == without

      # So for a server from before the state file named the code.
      other_code(state, "")
      {0, _, err} = run(["run", "--config", config])
      assert err =~ "note: the server now runs"
      third = state(state)
      assert third["token"] != second["token"]
      assert await_server(config) =~ "state     ready"

      # With the container image, the shell function does it.
      other_code(state, "code=other\n")
      System.put_env("SDMAP_SERVER", "shell")
      {0, _, err} = run(["build", "--config", config])
      System.delete_env("SDMAP_SERVER")
      refute err =~ "the server"
      assert %{"replace" => "yes"} = state(state)
      assert await_server(config) =~ "state     ready"

      # No new one can be started: the old one goes, with a warning.
      File.rm!(release)
      {0, _, err} = run(["build", "--config", config])
      assert err =~ "[outdated_server]"
      refute File.exists?(state)
      assert run(query) == without

      # A server that does not answer is not replaced.
      File.write!(state, "port=1\ntoken=x\ncode=other\n")
      {0, _, err} = run(["build", "--config", config])
      assert err =~ "[outdated_server]"
      refute File.exists?(state)
    after
      System.delete_env("SDMAP_SERVER")
      run(["server", "stop", "--config", config])
      Logger.configure(level: level)
    end
  end

  test "a server stops when its state file is gone or of another one", %{tmp_dir: dir} do
    config = setup_project(dir)
    {0, _, _} = run(["run", "--config", config])
    state = Path.join(dir, "sdmap/cache/server.state")
    level = Logger.level()

    try do
      server = serve(config)
      assert await_server(config) =~ "state     ready"
      File.rm!(state)
      assert Task.await(server) == 0

      server = serve(config)
      assert await_server(config) =~ "state     ready"
      other = "port=1\ntoken=other\n"
      File.write!(state <> ".new", other)
      File.rename!(state <> ".new", state)
      assert Task.await(server) == 0
      assert File.read!(state) == other
    after
      Logger.configure(level: level)
    end
  end

  # Asks the server of the project in `dir` with _sdmap_served of the
  # shell function; standard error goes through a file.
  # The shell function finds the server of a project of SDMap; this one,
  # of a configuration file, has its state file in its map cache.
  # The shell talks to the server of the configuration here, as to the
  # server of the user.
  @state_here ~S|_sdmap_state_file() { printf '%s\n' "${dir:-$PWD}/sdmap/cache/server.state"; }|

  defp shell_served(dir, args) do
    err = Path.join(dir, "shell.err")

    script =
      ~S(. "$1"; dir="$2"; err="$3"; shift 3; ) <>
        @state_here <> ~S(; _sdmap_served "$@" 2>"$err")

    sh = Path.expand("../shell/sdmap.sh", __DIR__)
    {out, code} = System.cmd("bash", ["-c", script, "bash", sh, dir, err | args])
    {code, out, File.read!(err)}
  end

  # Completes `line` in `dir` with the Bash completion of sdmap.sh, whose sdmap
  # would start a container, and returns the candidates.
  defp shell_complete(dir, line) do
    script = """
    . "$1"
    #{@state_here}
    sdmap() { echo "sdmap started" >&2; }
    COMP_LINE="$2"
    COMP_POINT=${#COMP_LINE}
    read -ra COMP_WORDS <<<"$COMP_LINE"
    COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
    _sdmap_complete
    printf '%s\\n' "${COMPREPLY[@]}"
    """

    sh = Path.expand("../shell/sdmap.sh", __DIR__)

    {out, 0} =
      System.cmd("bash", ["-c", script, "bash", sh, line], cd: dir, stderr_to_stdout: true)

    String.split(out, "\n", trim: true)
  end

  defp wait_for_fresh(args, tries \\ 200) do
    {code, out, err} = run(args)

    if err =~ "[stale_map]" and tries > 0 do
      Process.sleep(50)
      wait_for_fresh(args, tries - 1)
    else
      {code, out, err}
    end
  end

  test "the server protocol takes complete requests only" do
    alias SdmapCli.Server

    request = "SDM2\0tok\0/x/sdmap.json\x002\0query\0entries\0"
    assert Server.parse_request(request) == {:ok, "tok", "/x/sdmap.json", ["query", "entries"]}

    for cut <- 0..(byte_size(request) - 1) do
      assert Server.parse_request(binary_part(request, 0, cut)) == :more
    end

    assert {:error, "unknown protocol"} = Server.parse_request("HTTP/1.1 GET /\r\n")
    assert {:error, _} = Server.parse_request(request <> "more")
    assert {:error, _} = Server.parse_request("SDM2\0t\0c\0x\0")
    assert {:error, _} = Server.parse_request("SDM2\0t\0c\x00999\0")
    assert {:error, "not UTF-8"} = Server.parse_request("SDM2\0t\0c\x001\0\xFF\0")
  end
end
