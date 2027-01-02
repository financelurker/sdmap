# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCoreTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  alias SdmapCore.Snapshot

  @moduletag :tmp_dir

  test "acquire writes a valid snapshot with provenance", %{tmp_dir: dir} do
    config = write_config(dir)
    assert {:ok, report} = SdmapCore.acquire(config, plugins(), now: now())
    assert report.sources == %{"a" => :acquired, "b" => :acquired}

    {:ok, manifest} = Snapshot.read_manifest(Path.join(dir, "snapshot"))
    assert [%{"id" => "a"}, %{"id" => "b", "items" => [y, z]}] = manifest["sources"]
    assert y["key"] == "x.Y"
    assert y["retrieved_at"] == "2026-12-13T10:00:00Z"
    assert y["origin"] == "options"
    assert File.read!(Snapshot.blob_path(Path.join(dir, "snapshot"), z["sha256"])) == ""
  end

  test "build renders every output with the whole map", %{tmp_dir: dir} do
    config = write_config(dir)
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())

    assert [%{code: :note}, %{code: :note}] =
             report.diagnostics |> Enum.filter(&(&1.code == :note)) |> then(&[hd(&1), hd(&1)])

    assert length(report.map["elements"]) == 2 + 3 + 3

    one = File.read!(Path.join(dir, "out/one/elements.txt"))
    assert one =~ "unit x.Y\n"
    assert one =~ "unit p.Q\n"
    assert one =~ "function p.Q#run()V\n"
    assert File.read!(Path.join(dir, "out/two/elements.txt")) == one
    assert File.read!(Path.join(dir, "out/one/sub/links.txt")) =~ "references"
    assert File.exists?(Path.join(dir, "out/one/.sdmap-output"))
    assert File.exists?(Path.join(dir, "out/two/extra.txt"))
  end

  test "of the same link from two analyzers, the map has the one that is sure", %{tmp_dir: dir} do
    unsure = %{"type" => "fake", "options" => %{"unsure" => true}}

    heuristic = fn analyzers ->
      config = write_config(dir, %{"analyzers" => analyzers})
      {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
      {:ok, report} = SdmapCore.build(config, plugins())
      for %{"type" => "references"} = l <- report.map["links"], do: l["attributes"]["heuristic"]
    end

    assert heuristic.([unsure]) == [true]
    assert heuristic.([unsure, %{"type" => "dependent"}]) == [nil]
  end

  test "outputs get the default views, or the configured ones; empty views are warned", %{
    tmp_dir: dir
  } do
    config = write_config(dir)
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())
    assert File.read!(Path.join(dir, "out/one/views.txt")) == "code java \n"
    refute Enum.any?(report.diagnostics, &(&1.code == :empty_view))

    views = [
      %{"name" => "spring", "layers" => ["spring", "java"], "abstractions" => ["spring"]},
      %{"name" => "all", "abstractions" => "none"},
      %{"name" => "none", "layers" => ["nothing"]}
    ]

    config = write_config(dir, %{"views" => views})
    assert {:ok, report} = SdmapCore.build(config, plugins())

    assert File.read!(Path.join(dir, "out/one/views.txt")) ==
             "spring java,spring spring\nall java \nnone nothing \n"

    assert [warning] = Enum.filter(report.diagnostics, &(&1.code == :empty_view))
    assert warning.severity == :warning
    assert warning.location["pointer"] == "/views/2/layers"

    assert [unknown] = Enum.filter(report.diagnostics, &(&1.code == :unknown_abstraction))
    assert unknown.location["pointer"] == "/views/0/abstractions"
  end

  test "the build joins contracts whose address patterns overlap by matches links", %{
    tmp_dir: dir
  } do
    config = write_config(dir, %{"analyzers" => [%{"type" => "fake"}, %{"type" => "files"}]})
    plugins = plugins() ++ [SdmapCore.Test.Files]
    {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins)
    keys = Map.new(report.map["elements"], &{&1["id"], &1["key"]})

    matches =
      for l <- report.map["links"], l["type"] == "matches" do
        assert l["from"] < l["to"]
        {Enum.sort([keys[l["from"]], keys[l["to"]]]), l["attributes"]}
      end

    # Each written folder meets the trigger folder of both sources by its
    # end (one trigger per source, same contract id: they meet each other
    # by id, not by matches), and so do the two written folders.
    suffix = %{"basis" => "suffix", "heuristic" => true}

    assert Enum.sort(matches) ==
             Enum.sort([
               {["file - /out/a/orders/", "file - /out/b/orders/"], suffix},
               {["file - /in/orders/", "file - /out/a/orders/"], suffix},
               {["file - /in/orders/", "file - /out/a/orders/"], suffix},
               {["file - /in/orders/", "file - /out/b/orders/"], suffix},
               {["file - /in/orders/", "file - /out/b/orders/"], suffix}
             ])

    assert {:ok, again} = SdmapCore.build(config, plugins)
    assert again.map == report.map
  end

  test "building twice gives byte-identical outputs, and so does a re-acquire at another time", %{
    tmp_dir: dir
  } do
    config = write_config(dir)
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    {:ok, first_report} = SdmapCore.build(config, plugins())
    first = tree(Path.join(dir, "out"))
    {:ok, second_report} = SdmapCore.build(config, plugins())
    assert tree(Path.join(dir, "out")) == first
    assert first_report.map == second_report.map

    # A new acquire changes the retrieval time, so the snapshot ids change;
    # everything else stays.
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: fn -> ~U[2027-01-01 00:00:00Z] end)
    {:ok, third} = SdmapCore.build(config, plugins())
    assert third.map["elements"] == first_report.map["elements"]
    refute third.map["sources"] == first_report.map["sources"]
  end

  test "acquire and build report their progress in order; the result does not depend on it", %{
    tmp_dir: dir
  } do
    config = write_config(dir)
    test = self()
    progress = &send(test, {:progress, &1})

    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now(), progress: progress)

    assert events() == [
             {:sources, 2},
             {:source, "a", :started},
             {:source, "a", :acquired},
             {:source, "b", :started},
             {:source, "b", :acquired}
           ]

    {:ok, first} = SdmapCore.build(config, plugins(), progress: progress)
    outputs = tree(Path.join(dir, "out"))
    one = Path.join(dir, "out/one")
    two = Path.join(dir, "out/two")

    assert [
             {:cache, :keyed},
             {:cache, :miss},
             {:analyzers, 7},
             {:analyzer, "fake", :started},
             {:analyzer, "fake", {:progress, 1, 2, "sources"}},
             {:analyzer, "fake", {:progress, 2, 2, "sources"}},
             {:analyzer, "fake", {:done, [%{code: :note, location: %{"analyzer" => "fake"}}]}}
             | rest
           ] = events()

    assert {:analyzer, "dependent", {:done, []}} in rest

    {checking, rest} =
      rest
      |> Enum.drop_while(&(elem(&1, 0) == :analyzer))
      |> Enum.split_with(&match?({:map, {:checking, _, _}}, &1))

    {written, rest} =
      Enum.split_with(rest, &match?({:output, _, {:progress, _, _, "files written"}}, &1))

    # Each output's files, written one at a time.
    assert written ==
             for(
               out <- [one, two],
               total = out |> Path.join("**") |> Path.wildcard() |> Enum.count(&File.regular?/1),
               done <- 0..total,
               do: {:output, out, {:progress, done, total, "files written"}}
             )

    assert [
             {:map, :started},
             {:map, {:built, 8, links, diagnostics}},
             {:outputs, 2}
             | outputs_events
           ] = rest

    assert in_turn(outputs_events, [one, two]) == [written: one, written: two]

    assert links == length(first.map["links"])
    # The map check counts its elements and links, one at a time here.
    assert checking == for(done <- 0..(8 + links), do: {:map, {:checking, done, 8 + links}})
    assert diagnostics == first.diagnostics

    {:ok, second} = SdmapCore.build(config, plugins(), progress: progress)

    assert [
             {:cache, :keyed},
             {:cache, :hit},
             {:map, :started},
             {:map, {:built, 8, ^links, ^diagnostics}},
             {:outputs, 2}
             | kept
           ] = events()

    assert in_turn(kept, [one, two]) == [kept: one, kept: two]

    File.rm_rf!(Path.join(dir, "sdmap/cache"))
    {:ok, quiet} = SdmapCore.build(config, plugins())
    assert first.map == second.map
    assert quiet.map == first.map
    assert tree(Path.join(dir, "out")) == outputs
  end

  # Outputs render at the same time: each starts before it ends, and they
  # end in the configured order.
  defp in_turn(events, dirs) do
    assert Enum.sort(for {:output, dir, :started} <- events, do: dir) == Enum.sort(dirs)

    for dir <- dirs do
      assert Enum.find_index(events, &(&1 == {:output, dir, :started})) <
               Enum.find_index(events, &match?({:output, ^dir, s} when s != :started, &1))
    end

    for {:output, dir, status} <- events, status != :started, do: {status, dir}
  end

  defp events do
    receive do
      {:progress, event} -> [event | events()]
    after
      0 -> []
    end
  end

  test "the order of sources and analyzers in the configuration does not change the map", %{
    tmp_dir: dir
  } do
    a = Path.join(dir, "a")
    b = Path.join(dir, "b")
    File.mkdir_p!(a)
    File.mkdir_p!(b)
    config_a = write_config(a)
    doc = config_a |> File.read!() |> JSON.decode!()

    config_b =
      write_config(b, %{
        "sources" => Enum.reverse(doc["sources"]),
        "analyzers" => Enum.reverse(doc["analyzers"])
      })

    for c <- [config_a, config_b], do: {:ok, _} = SdmapCore.acquire(c, plugins(), now: now())
    {:ok, ra} = SdmapCore.build(config_a, plugins())
    {:ok, rb} = SdmapCore.build(config_b, plugins())
    assert ra.map == rb.map
    assert tree(Path.join(a, "out")) == tree(Path.join(b, "out"))
  end

  test "a crashing analyzer is reported, the build goes on", %{tmp_dir: dir} do
    config = write_config(dir, %{"analyzers" => [%{"type" => "fake"}, %{"type" => "crashing"}]})
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())

    assert Enum.any?(
             report.diagnostics,
             &(&1.code == :analyzer_crashed and &1.location["analyzer"] == "crashing")
           )

    assert File.exists?(Path.join(dir, "out/one/elements.txt"))
  end

  test "later analyzers add layers and new attributes to existing elements", %{tmp_dir: dir} do
    config =
      write_config(dir, %{"analyzers" => [%{"type" => "enricher"}, %{"type" => "fake"}]})

    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())
    classes = for e <- report.map["elements"], e["type"] == "unit", do: e
    assert classes != []

    for c <- classes do
      assert c["layers"] == ["extra", "java"]
      assert c["attributes"]["role"] == "bean"
      assert is_binary(c["attributes"]["content"])
    end

    assert Enum.all?(report.diagnostics, &(&1.severity != :error))
  end

  test "enrichments never change what is there nor add what the analyzer does not provide; such ones are left out",
       %{
         tmp_dir: dir
       } do
    for kind <- ~w(conflict twice unknown layer undeclared) do
      sub = Path.join(dir, kind)
      File.mkdir_p!(sub)

      config =
        write_config(sub, %{
          "analyzers" => [
            %{"type" => "fake"},
            %{"type" => "enricher", "options" => %{"case" => kind}}
          ]
        })

      {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
      assert {:ok, report} = SdmapCore.build(config, plugins())

      errors = Enum.filter(report.diagnostics, &(&1.severity == :error))
      assert errors != [], kind

      for e <- errors,
          do: assert(%{code: :invalid_contribution, location: %{"analyzer" => "enricher"}} = e)

      for e <- report.map["elements"] do
        # Of two that set the same attribute, the first one counts.
        assert is_map_key(e["attributes"], "role") == (kind == "twice" and e["type"] == "unit")
        refute "extra" in e["layers"]
        refute e["attributes"]["content"] == "changed"
      end
    end
  end

  test "elements without a name are reported by their keys and left out", %{tmp_dir: dir} do
    enricher = %{"type" => "enricher", "options" => %{"case" => "nameless"}}
    config = write_config(dir, %{"analyzers" => [%{"type" => "fake"}, enricher]})
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())

    keys = for %{"type" => "unit"} = e <- report.map["elements"], do: e["key"]
    refute Enum.any?(keys, &String.ends_with?(&1, "$"))

    errors = Enum.filter(report.diagnostics, &(&1.severity == :error))
    assert Enum.all?(errors, &(&1.code == :invalid_contribution))

    assert Enum.sort(Enum.map(errors, & &1.message)) ==
             for(key <- Enum.sort(keys), do: "left out (it has no name): the unit #{key}$")
  end

  test "enrichments add entries to diagnostics, joined and sorted", %{tmp_dir: dir} do
    plugins = plugins() ++ [SdmapCore.Test.Screens, SdmapCore.Test.Diagnoser]

    for {kind, options} <- [{"valid", %{}}, {"invalid", %{"case" => "invalid"}}] do
      sub = Path.join(dir, kind)
      File.mkdir_p!(sub)

      config =
        write_config(sub, %{
          "analyzers" => [
            %{"type" => "fake"},
            %{"type" => "screens"},
            %{"type" => "diagnoser", "options" => options}
          ]
        })

      {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
      assert {:ok, report} = SdmapCore.build(config, plugins)
      screens = for e <- report.map["elements"], e["type"] == "screen", do: e
      assert screens != []

      case kind do
        "valid" ->
          for screen <- screens do
            assert screen["attributes"]["diagnostics"] == [
                     %{
                       "code" => "unserved_request",
                       "analyzer" => "diagnoser",
                       "line" => 2,
                       "detail" => "GET /"
                     },
                     %{"code" => "malformed_markup", "analyzer" => "screens", "line" => 9}
                   ]
          end

        "invalid" ->
          assert [%{code: :invalid_contribution, location: %{"analyzer" => "diagnoser"}} | _] =
                   Enum.filter(report.diagnostics, &(&1.severity == :error))

          codes = for s <- screens, d <- s["attributes"]["diagnostics"], do: d["code"]
          assert Enum.uniq(codes) == ~w(invalid_contribution malformed_markup)
      end
    end
  end

  test "enrichments add to graph data of the same kind", %{tmp_dir: dir} do
    plugins = plugins() ++ [SdmapCore.Test.Nodes, SdmapCore.Test.MoreNodes]

    for {kind, properties, errors} <- [
          {"node", ["released", "title"], []},
          {"relationship", ["title"], [:invalid_contribution]}
        ] do
      sub = Path.join(dir, kind)
      File.mkdir_p!(sub)

      config =
        write_config(sub, %{
          "analyzers" => [
            %{"type" => "fake"},
            %{"type" => "nodes"},
            %{"type" => "more_nodes", "options" => %{"kind" => kind}}
          ]
        })

      {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
      assert {:ok, report} = SdmapCore.build(config, plugins)
      assert [_ | _] = datasets = Enum.filter(report.map["elements"], &(&1["type"] == "dataset"))

      for %{"attributes" => %{"graph" => graph}} <- datasets,
          do: assert(Enum.map(graph["properties"], & &1["name"]) == properties)

      codes = for %{severity: :error, code: code} <- report.diagnostics, do: code
      assert Enum.uniq(codes) == errors
    end
  end

  test "an analyzer adds `persists` or `transaction` to a call that another found, and nothing else",
       %{tmp_dir: dir} do
    plugins = plugins() ++ [SdmapCore.Test.Endless, SdmapCore.Test.Storing]

    for {kind, marked, errors} <- [
          {"same", 1, []},
          {"begun", 0, []},
          {"changed", 0, [:invalid_contribution]},
          {"new", 0, [:invalid_contribution]}
        ] do
      sub = Path.join(dir, kind)
      File.mkdir_p!(sub)
      storing = %{"type" => "storing", "options" => %{"case" => kind}}
      analyzers = [%{"type" => "fake"}, %{"type" => "endless"}, storing]
      config = write_config(sub, %{"analyzers" => analyzers})
      {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
      assert {:ok, report} = SdmapCore.build(config, plugins)
      calls = for %{"type" => "calls"} = l <- report.map["links"], do: l["attributes"]
      assert Enum.count(calls, &(&1["persists"] == "possible")) == marked
      assert Enum.count(calls, &(&1["transaction"] == %{})) == if(kind == "begun", do: 1, else: 0)
      refute Enum.any?(calls, &(&1["order"] == 7))
      assert for(%{severity: :error, code: code} <- report.diagnostics, do: code) == errors
    end
  end

  test "a dataset says what the entries of the application do to it", %{tmp_dir: dir} do
    plugins = plugins() ++ [SdmapCore.Test.Nodes, SdmapCore.Test.Reader]
    analyzers = for type <- ~w(fake nodes reader), do: %{"type" => type}
    config = write_config(dir, %{"analyzers" => analyzers})
    {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
    {:ok, report} = SdmapCore.build(config, plugins)
    assert for(%{severity: :error} = d <- report.diagnostics, do: d) == []
    elements = report.map["elements"]

    assert %{"id" => entry} = Enum.find(elements, &(&1["name"] == "GET /movies"))
    assert [_ | _] = datasets = Enum.filter(elements, &(&1["type"] == "dataset"))

    usage = %{"accesses" => [%{"entry" => entry, "operations" => ["read"]}]}
    assert Enum.all?(datasets, &(&1["attributes"]["usage"] == usage))
  end

  test "an attribute that breaks the specification is left out alone, and the build says where",
       %{tmp_dir: dir} do
    plugins = plugins() ++ [SdmapCore.Test.Flows, SdmapCore.Test.MoreSteps]

    config = fn nodes ->
      write_config(dir, %{
        "analyzers" => [
          %{"type" => "fake"},
          %{"type" => "flows"},
          %{"type" => "more_steps", "options" => %{"nodes" => nodes}}
        ]
      })
    end

    {:ok, _} = SdmapCore.acquire(config.([1, 2]), plugins, now: now())
    {:ok, valid} = SdmapCore.build(config.([1, 2]), plugins)

    # From the cache as from the analysis.
    for _ <- 1..2 do
      {:ok, report} = SdmapCore.build(config.([-1]), plugins)

      errors = for %{severity: :error} = d <- report.diagnostics, do: d
      functions = for %{"type" => "function"} = e <- report.map["elements"], do: e
      assert Enum.map(errors, & &1.location["element"]) == Enum.map(functions, & &1["id"])

      for error <- errors do
        assert %{code: :invalid_contribution, location: %{"analyzer" => "more_steps"}} = error

        assert error.message =~
                 ~r"^\S+: left out \(attributes/steps/\d/nodes/0 must be at least 0\): its attribute steps$"
      end

      for f <- functions do
        assert [%{"code" => "invalid_contribution", "analyzer" => "more_steps"}] =
                 f["attributes"]["diagnostics"]
      end

      without = fn map ->
        for e <- map["elements"],
            do: %{e | "attributes" => Map.drop(e["attributes"], ~w(steps diagnostics))}
      end

      assert without.(report.map) == without.(valid.map)
      assert report.map["links"] == valid.map["links"]
    end
  end

  test "enrichments add containers; what contradicts them is left out; an entity stays one", %{
    tmp_dir: dir
  } do
    plugins = plugins() ++ [SdmapCore.Test.Boxes, SdmapCore.Test.MoreBoxes]

    config =
      write_config(dir, %{
        "analyzers" => for(type <- ~w(fake boxes more_boxes), do: %{"type" => type})
      })

    {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins)

    assert [_ | _] =
             found =
             for(%{"attributes" => %{"containers" => c}} <- report.map["elements"], do: c)

    assert Enum.uniq(found) == [
             %{"a.Box" => %{"holds" => "one"}, "a.List" => %{"holds" => "many"}}
           ]

    assert ["entity"] =
             Enum.uniq(
               for %{"attributes" => %{"stored_as" => s}} <- report.map["elements"], do: s
             )

    warnings = for %{code: :conflicting_container} = d <- report.diagnostics, do: d
    assert length(warnings) == length(found)
    assert Enum.all?(warnings, &(&1.severity == :warning and &1.message =~ "a.Box"))
  end

  test "enrichments add steps to a control flow, but none that crosses another", %{tmp_dir: dir} do
    plugins = plugins() ++ [SdmapCore.Test.Flows, SdmapCore.Test.MoreSteps]

    for {nodes, layers, codes} <- [
          {[0, 1, 2, 3], ["high", "low"], []},
          {[1, 2], ["low", "high"], []},
          {[2, 3], ["low"], [:crossing_step]}
        ] do
      sub = Path.join(dir, Enum.join(nodes))
      File.mkdir_p!(sub)

      config =
        write_config(sub, %{
          "analyzers" => [
            %{"type" => "fake"},
            %{"type" => "flows"},
            %{"type" => "more_steps", "options" => %{"nodes" => nodes}}
          ]
        })

      {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
      assert {:ok, report} = SdmapCore.build(config, plugins)

      assert [_ | _] =
               functions = Enum.filter(report.map["elements"], &(&1["type"] == "function"))

      for %{"attributes" => %{"steps" => steps}} <- functions,
          do: assert(Enum.map(steps, & &1["layer"]) == layers)

      found = for %{code: :crossing_step} = d <- report.diagnostics, do: {d.severity, d.code}
      assert Enum.uniq(found) == for(code <- codes, do: {:warning, code})
    end
  end

  test "an entry that runs too much code to follow its objects is named", %{tmp_dir: dir} do
    plugins = plugins() ++ [SdmapCore.Test.Endless]
    analyzers = for type <- ~w(fake endless), do: %{"type" => type}
    config = write_config(dir, %{"analyzers" => analyzers})

    {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins)

    assert [_ | _] = found = for(%{code: :entry_not_followed} = d <- report.diagnostics, do: d)
    entries = for %{"type" => "operation"} = e <- report.map["elements"], do: e["id"]
    assert Enum.sort(for d <- found, do: d.location["element"]) == Enum.sort(entries)
    assert Enum.all?(found, &(&1.severity == :warning and &1.message =~ "GET /long"))
  end

  test "a method with other code for too many classes is named", %{tmp_dir: dir} do
    plugins = plugins() ++ [SdmapCore.Test.Template]
    analyzers = for type <- ~w(fake template), do: %{"type" => type}
    config = write_config(dir, %{"analyzers" => analyzers})

    {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins)

    assert [found] = for(%{code: :classes_not_followed} = d <- report.diagnostics, do: d)
    run = Enum.find(report.map["elements"], &(&1["key"] == "Base#run"))
    assert found.location["element"] == run["id"]
    assert found.severity == :warning and found.message =~ "run runs other code"
  end

  test "the map records every analyzer with its version and status", %{tmp_dir: dir} do
    config =
      write_config(dir, %{
        "analyzers" => [
          %{"type" => "crashing"},
          %{"type" => "dependent"},
          %{"type" => "fake", "enabled" => false}
        ]
      })

    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())

    version = :sdmap_core |> Application.spec(:vsn) |> List.to_string()

    assert report.map["analyzers"] == [
             %{"type" => "afterward", "version" => version, "status" => "not_applicable"},
             %{"type" => "auto", "version" => version, "status" => "not_applicable"},
             %{"type" => "crashing", "version" => version, "status" => "failed"},
             %{"type" => "dependent", "version" => version, "status" => "skipped"},
             %{"type" => "enricher", "version" => version, "status" => "not_applicable"},
             %{"type" => "fake", "version" => version, "status" => "excluded"},
             %{"type" => "hosting", "version" => version, "status" => "not_applicable"}
           ]

    assert Enum.any?(
             report.diagnostics,
             &(&1.message =~ "requires the analyzers fake, which did not run")
           )

    refute File.read!(Path.join(dir, "out/two/elements.txt")) =~ "unit"
  end

  test "an analyzer that is not listed runs when it applies, after what it requires", %{
    tmp_dir: dir
  } do
    config = write_config(dir, %{"analyzers" => [%{"type" => "fake"}]})
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())

    status = Map.new(report.map["analyzers"], &{&1["type"], &1["status"]})
    assert status["fake"] == "ran"
    assert status["auto"] == "ran"
    assert status["enricher"] == "not_applicable"

    classes = for e <- report.map["elements"], e["type"] == "unit", do: e
    assert classes != [] and Enum.all?(classes, &(&1["attributes"]["auto"] == true))
  end

  test "an analyzer runs after those it should run after, if they run", %{tmp_dir: dir} do
    config = write_config(dir, %{"analyzers" => [%{"type" => "fake"}]})
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())

    # `afterward` comes before `auto` by type, but waits for it.
    classes = for e <- report.map["elements"], e["type"] == "unit", do: e
    assert classes != [] and Enum.all?(classes, &(&1["attributes"]["saw_auto"] == true))

    # Without `auto`, it runs all the same.
    config =
      write_config(dir, %{
        "analyzers" => [%{"type" => "fake"}, %{"type" => "auto", "enabled" => false}]
      })

    assert {:ok, report} = SdmapCore.build(config, plugins())
    status = Map.new(report.map["analyzers"], &{&1["type"], &1["status"]})
    assert status["afterward"] == "ran"
    classes = for e <- report.map["elements"], e["type"] == "unit", do: e
    assert classes != [] and Enum.all?(classes, &(&1["attributes"]["saw_auto"] == false))
  end

  test "an excluded analyzer does not run, even if it applies", %{tmp_dir: dir} do
    config =
      write_config(dir, %{
        "analyzers" => [%{"type" => "fake"}, %{"type" => "auto", "enabled" => false}]
      })

    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())

    assert %{"type" => "auto", "status" => "excluded"} in Enum.map(
             report.map["analyzers"],
             &Map.delete(&1, "version")
           )

    refute Enum.any?(report.map["elements"], &Map.has_key?(&1["attributes"], "auto"))
  end

  test "without listed analyzers, only those that apply run", %{tmp_dir: dir} do
    config = write_config(dir, %{"analyzers" => []})
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())

    assert Enum.all?(report.map["analyzers"], &(&1["status"] == "not_applicable"))
    assert report.map["elements"] == []
  end

  test "an analyzer whose requirement is missing is skipped", %{tmp_dir: dir} do
    config = write_config(dir, %{"analyzers" => [%{"type" => "dependent"}]})
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())
    assert [%{code: :analyzer_skipped}] = report.diagnostics
    assert report.map["elements"] == []
  end

  test "a failing source keeps its previous entry and is reported", %{tmp_dir: dir} do
    config = write_config(dir)
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    doc = config |> File.read!() |> JSON.decode!()
    [b, a] = doc["sources"]
    write_config(dir, %{"sources" => [b, put_in(a, ["options", "items"], %{"fail" => ""})]})

    assert {:ok, report} =
             SdmapCore.acquire(config, plugins(), now: fn -> ~U[2027-01-01 00:00:00Z] end)

    assert report.sources == %{"a" => :failed, "b" => :acquired}
    assert [%{code: :failed, location: %{"source" => "a"}}] = report.diagnostics
    {:ok, manifest} = Snapshot.read_manifest(Path.join(dir, "snapshot"))
    assert [%{"items" => [%{"retrieved_at" => "2026-12-13T10:00:00Z"}]}, _] = manifest["sources"]
  end

  test "frozen sources keep their entry; missing ones are errors", %{tmp_dir: dir} do
    config = write_config(dir)
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    doc = config |> File.read!() |> JSON.decode!()
    [b, a] = doc["sources"]
    new = %{"id" => "c", "type" => "fake", "mode" => "frozen"}
    write_config(dir, %{"sources" => [b, Map.put(a, "mode", "frozen"), new]})

    assert {:ok, report} =
             SdmapCore.acquire(config, plugins(), now: fn -> ~U[2027-01-01 00:00:00Z] end)

    assert report.sources == %{"a" => :kept, "b" => :acquired, "c" => :failed}
    {:ok, manifest} = Snapshot.read_manifest(Path.join(dir, "snapshot"))

    assert [
             %{
               "id" => "a",
               "mode" => "frozen",
               "items" => [%{"retrieved_at" => "2026-12-13T10:00:00Z"}]
             },
             %{"id" => "b"}
           ] = manifest["sources"]

    assert {:error, [%{code: :source_not_in_snapshot, location: %{"source" => "c"}}]} =
             SdmapCore.build(config, plugins())
  end

  test "build without a snapshot is an error", %{tmp_dir: dir} do
    assert {:error, [%{code: :missing_snapshot}]} = SdmapCore.build(write_config(dir), plugins())
  end

  test "a corrupted blob is reported by the analyzer that reads it", %{tmp_dir: dir} do
    config = write_config(dir, %{"analyzers" => [%{"type" => "fake"}]})
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    {:ok, manifest} = Snapshot.read_manifest(Path.join(dir, "snapshot"))
    [%{"items" => [item]} | _] = manifest["sources"]
    File.write!(Snapshot.blob_path(Path.join(dir, "snapshot"), item["sha256"]), "tampered")

    # The fake analyzer matches {:ok, _} on reads, so it crashes and is reported.
    assert {:ok, report} = SdmapCore.build(config, plugins())
    assert [%{code: :analyzer_crashed}] = Enum.reject(report.diagnostics, &(&1.code == :note))
  end

  test "unknown plugins and invalid options are configuration errors", %{tmp_dir: dir} do
    config =
      write_config(dir, %{
        "sources" => [
          %{"id" => "a", "type" => "nope", "mode" => "refreshed"},
          %{"id" => "b", "type" => "fake", "mode" => "refreshed"}
        ],
        "outputs" => [%{"type" => "html", "path" => "out"}]
      })

    assert {:error, errors} = SdmapCore.acquire(config, plugins())

    assert Enum.map(errors, & &1.location["pointer"]) == [
             "/sources/0/type",
             "/sources/1/options/items"
           ]

    {:error, errors} = SdmapCore.build(config, plugins())
    assert [%{code: :unknown_plugin, location: %{"pointer" => "/outputs/0/type"}}] = errors
  end

  test "analyzers get the dialects SDMap knows, sorted, with their options", %{tmp_dir: dir} do
    config =
      write_config(dir, %{
        "analyzers" => [%{"type" => "fake"}, %{"type" => "hosting"}],
        "dialects" => [%{"type" => "zeta", "options" => %{"x" => 1}}]
      })

    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())

    [class | _] = for e <- report.map["elements"], e["type"] == "unit", do: e

    assert class["attributes"]["dialects"] == [
             %{"type" => "alpha", "options" => %{}},
             %{"type" => "zeta", "options" => %{"x" => 1}}
           ]

    # An excluded dialect is left out.
    config =
      write_config(dir, %{
        "analyzers" => [%{"type" => "fake"}, %{"type" => "hosting"}],
        "dialects" => [%{"type" => "alpha", "enabled" => false}]
      })

    assert {:ok, report} = SdmapCore.build(config, plugins())
    [class | _] = for e <- report.map["elements"], e["type"] == "unit", do: e
    assert class["attributes"]["dialects"] == [%{"type" => "zeta", "options" => %{}}]
  end

  test "analyzers get the types of the analyzers of the build", %{tmp_dir: dir} do
    config = write_config(dir, %{"analyzers" => [%{"type" => "fake"}, %{"type" => "hosting"}]})
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())
    [class | _] = for e <- report.map["elements"], e["type"] == "unit", do: e
    all = class["attributes"]["analyzers"]
    assert all == Enum.sort(all)
    assert "crashing" in all and "hosting" in all and "fake" in all

    # An excluded analyzer is not one of the build.
    config =
      write_config(dir, %{
        "analyzers" => [
          %{"type" => "fake"},
          %{"type" => "hosting"},
          %{"type" => "crashing", "enabled" => false}
        ]
      })

    assert {:ok, report} = SdmapCore.build(config, plugins())
    [class | _] = for e <- report.map["elements"], e["type"] == "unit", do: e
    assert class["attributes"]["analyzers"] == all -- ["crashing"]
  end

  test "unknown dialects and invalid dialect options are configuration errors", %{
    tmp_dir: dir
  } do
    config =
      write_config(dir, %{
        "dialects" => [%{"type" => "nope"}, %{"type" => "zeta", "options" => %{"bad" => 1}}]
      })

    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:error, errors} = SdmapCore.build(config, plugins())

    assert Enum.map(errors, &{&1.code, &1.location["pointer"]}) == [
             {:unknown_plugin, "/dialects/0/type"},
             {:invalid_options, "/dialects/1/options/bad"}
           ]

    assert hd(errors).message =~ "no dialect of type \"nope\" (known: alpha, zeta)"
  end

  test "invalid configurations are reported with pointers", %{tmp_dir: dir} do
    config = write_config(dir, %{"snapshot" => "../outside", "extra" => true})
    assert {:error, errors} = SdmapCore.acquire(config, plugins())
    assert Enum.map(errors, & &1.location["pointer"]) == ["/extra", "/snapshot"]

    File.write!(config, "{")
    assert {:error, [%{code: :invalid_config}]} = SdmapCore.build(config, plugins())

    assert {:error, [%{code: :unreadable_config}]} =
             SdmapCore.build(Path.join(dir, "missing.json"), plugins())
  end

  test "a configuration with visibility levels names the members to delete", %{tmp_dir: dir} do
    config =
      write_config(dir, %{
        "visibility" => %{"levels" => ["public"], "default" => "public"},
        "sources" => [
          %{
            "id" => "a",
            "type" => "fake",
            "mode" => "refreshed",
            "visibility" => "public",
            "options" => %{"items" => %{}}
          }
        ],
        "outputs" => [%{"type" => "lines", "path" => "out", "max_visibility" => "public"}],
        "extra" => true
      })

    assert {:error, errors} = SdmapCore.build(config, plugins())

    assert Enum.map(errors, &{&1.location["pointer"], &1.message}) == [
             {"/extra", "/extra: is not an allowed member"},
             {"/outputs/0/max_visibility",
              "/outputs/0/max_visibility: SDMap has no visibility levels any more; delete this member"},
             {"/sources/0/visibility",
              "/sources/0/visibility: SDMap has no visibility levels any more; delete this member"},
             {"/visibility",
              "/visibility: SDMap has no visibility levels any more; delete this member"}
           ]
  end

  test "outputs never replace a directory SDMap did not create, nor write unsafe paths", %{
    tmp_dir: dir
  } do
    config =
      write_config(dir, %{
        "outputs" => [%{"type" => "lines", "path" => "mine"}]
      })

    File.mkdir_p!(Path.join(dir, "mine"))
    File.write!(Path.join(dir, "mine/keep.txt"), "precious")
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    assert {:ok, report} = SdmapCore.build(config, plugins())
    assert [%{code: :foreign_output_dir}] = Enum.reject(report.diagnostics, &(&1.code == :note))
    assert File.read!(Path.join(dir, "mine/keep.txt")) == "precious"

    for bad <- ["../escape.txt", "/abs.txt", "a//b", "a\\b", ".sdmap-output"] do
      write_config(dir, %{
        "outputs" => [
          %{
            "type" => "lines",
            "path" => "out",
            "options" => %{"extra" => bad}
          }
        ]
      })

      assert {:ok, report} = SdmapCore.build(config, plugins())

      assert [%{code: :unsafe_output_path}] = Enum.reject(report.diagnostics, &(&1.code == :note)),
             bad
    end

    refute File.exists?(Path.join(dir, "escape.txt"))
  end

  test "stale output files are removed on rebuild", %{tmp_dir: dir} do
    config = write_config(dir)
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    {:ok, _} = SdmapCore.build(config, plugins())
    File.write!(Path.join(dir, "out/one/stale.txt"), "old")
    {:ok, _} = SdmapCore.build(config, plugins())
    refute File.exists?(Path.join(dir, "out/one/stale.txt"))
  end

  test "acquire prunes blobs that nothing references", %{tmp_dir: dir} do
    config = write_config(dir)
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())
    doc = config |> File.read!() |> JSON.decode!()
    [b, _a] = doc["sources"]
    write_config(dir, %{"sources" => [b]})
    {:ok, _} = SdmapCore.acquire(config, plugins(), now: now())

    blobs = dir |> Path.join("snapshot/blobs/sha256/*/*") |> Path.wildcard()
    assert length(blobs) == 2
  end
end
