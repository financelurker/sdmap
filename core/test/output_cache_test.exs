# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.OutputCacheTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  alias SdmapCore.OutputCache

  @moduletag :tmp_dir

  # The output of the tests, which gives `sources.txt` alone when only the
  # snapshots of the sources are new, or what the option `update` says.
  defmodule Updating do
    @moduledoc false
    @behaviour SdmapSdk.Output
    alias SdmapCore.Test.Output

    @impl true
    def type, do: "updating"
    @impl true
    defdelegate sdk_version, to: Output
    @impl true
    defdelegate validate_options(options), to: Output
    @impl true
    defdelegate render(input, options), to: Output

    @impl true
    def update_sources(input, options, read) do
      {:ok, _} = read.("sources.txt")
      :error = read.("../two/sources.txt")

      case options["update"] do
        "render" -> :render
        "other" -> {:ok, [{"other.txt", "x"}]}
        "raise" -> raise "no update"
        _ -> {:ok, Enum.filter(elem(render(input, options), 1), &(elem(&1, 0) == "sources.txt"))}
      end
    end
  end

  # An output that keeps the names of its elements, and tells the test what it gets.
  defmodule Keeping do
    @moduledoc false
    @behaviour SdmapSdk.Output
    alias SdmapCore.Test.Output

    @impl true
    def type, do: "keeping"
    @impl true
    defdelegate sdk_version, to: Output
    @impl true
    defdelegate validate_options(options), to: Output
    @impl true
    defdelegate render(input, options), to: Output

    @impl true
    def render_after(input, options, state) do
      send(:keeping_test, {:state, state})
      if options["fails"] && state, do: raise("cannot read it")
      {:ok, files} = render(input, options)
      {:ok, files, inspect(Enum.map(input.elements, & &1.name))}
    end
  end

  defp acquired(dir, overrides \\ %{}) do
    path = write_config(dir, overrides)
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    path
  end

  defp dirs(dir), do: [Path.join(dir, "out/one"), Path.join(dir, "out/two")]

  test "a second build keeps the outputs it would write again", %{tmp_dir: dir} do
    path = acquired(dir)
    assert {:ok, first} = SdmapCore.build(path, plugins())
    assert first.kept == []
    assert first.outputs == dirs(dir)
    outputs = tree(Path.join(dir, "out"))

    assert {:ok, second} = SdmapCore.build(path, plugins())
    assert second.kept == dirs(dir)
    assert second.outputs == dirs(dir)
    assert second.map == first.map
    assert tree(Path.join(dir, "out")) == outputs

    # Without the cache, every output is rendered.
    File.rm_rf!(Path.join(dir, "sdmap/cache"))
    assert {:ok, third} = SdmapCore.build(path, plugins())
    assert third.kept == []
    assert tree(Path.join(dir, "out")) == outputs
  end

  test "a changed, removed or added file renders the output again", %{tmp_dir: dir} do
    path = acquired(dir)
    {:ok, _} = SdmapCore.build(path, plugins())
    outputs = tree(Path.join(dir, "out"))
    [one, two] = dirs(dir)

    changes = [
      fn -> File.write!(Path.join(one, "elements.txt"), "changed\n") end,
      # Same size, other content.
      fn ->
        file = Path.join(one, "sources.txt")
        content = File.read!(file)
        File.write!(file, String.duplicate("z", byte_size(content)))
      end,
      fn -> File.rm!(Path.join(one, "sub/links.txt")) end,
      fn -> File.write!(Path.join(one, "stray.txt"), "x") end,
      fn -> File.mkdir_p!(Path.join(one, "empty/dir")) end
    ]

    for change <- changes do
      change.()
      assert {:ok, report} = SdmapCore.build(path, plugins())
      assert report.kept == [two]
      assert tree(Path.join(dir, "out")) == outputs
    end

    # A removed directory too.
    File.rm_rf!(two)
    assert {:ok, %{kept: [^one]}} = SdmapCore.build(path, plugins())
    assert tree(Path.join(dir, "out")) == outputs
  end

  test "other options, views or snapshots render the outputs again", %{tmp_dir: dir} do
    path = acquired(dir)
    {:ok, _} = SdmapCore.build(path, plugins())
    config = path |> File.read!() |> JSON.decode!()

    # Other options of one output.
    outputs =
      List.update_at(config["outputs"], 1, &Map.put(&1, "options", %{"extra" => "more.txt"}))

    File.write!(path, JSON.encode!(Map.put(config, "outputs", outputs)))
    [one, two] = dirs(dir)
    assert {:ok, %{kept: [^one]}} = SdmapCore.build(path, plugins())
    assert File.exists?(Path.join(two, "more.txt"))
    refute File.exists?(Path.join(two, "extra.txt"))

    # Other views.
    config = path |> File.read!() |> JSON.decode!()
    File.write!(path, JSON.encode!(Map.put(config, "views", [%{"name" => "all"}])))
    assert {:ok, %{kept: []}} = SdmapCore.build(path, plugins())
    assert File.read!(Path.join(one, "views.txt")) =~ "all"
    assert {:ok, %{kept: [^one, ^two]}} = SdmapCore.build(path, plugins())

    # A new snapshot of the same content: its id is in the outputs.
    sources = File.read!(Path.join(one, "sources.txt"))
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: fn -> ~U[2026-12-14 10:00:00Z] end)
    assert {:ok, %{kept: []}} = SdmapCore.build(path, plugins())
    assert File.read!(Path.join(one, "sources.txt")) != sources
  end

  test "a new snapshot of the same content replaces only the files that name it", %{tmp_dir: dir} do
    plugins = [Updating | plugins()]
    one = Path.join(dir, "out/one")

    for update <- [nil, "render", "other", "raise"] do
      output = %{"type" => "updating", "path" => "out/one", "options" => %{"update" => update}}
      path = write_config(dir, %{"outputs" => [output]})
      {:ok, _} = SdmapCore.acquire(path, plugins, now: now())
      File.rm_rf!(Path.join(dir, "sdmap/cache"))
      {:ok, _} = SdmapCore.build(path, plugins)
      for file <- Map.keys(tree(one)), do: File.touch!(Path.join(one, file), 0)

      {:ok, _} = SdmapCore.acquire(path, plugins, now: fn -> ~U[2026-12-14 10:00:00Z] end)
      me = self()
      progress = fn event -> send(me, {update, event}) end
      assert {:ok, %{kept: []}} = SdmapCore.build(path, plugins, progress: progress)
      updated = tree(one)

      written =
        for file <- Map.keys(updated),
            File.stat!(Path.join(one, file), time: :posix).mtime != 0,
            do: file

      assert written == ["sources.txt"]
      # Only an output rendered whole goes through all its files.
      whole =
        {:output, one, {:progress, map_size(updated) - 1, map_size(updated) - 1, "files written"}}

      if update,
        do: assert_received({^update, ^whole}),
        else: refute_received({^update, ^whole})

      # The next build keeps them, and they are what a whole rendering gives.
      assert {:ok, %{kept: [^one]}} = SdmapCore.build(path, plugins)
      File.rm_rf!(Path.join(dir, "sdmap/cache"))
      {:ok, _} = SdmapCore.build(path, plugins)
      assert tree(one) == updated
    end
  end

  test "a changed file and a new snapshot render the output whole", %{tmp_dir: dir} do
    plugins = [Updating | plugins()]
    path = write_config(dir, %{"outputs" => [%{"type" => "updating", "path" => "out/one"}]})
    {:ok, _} = SdmapCore.acquire(path, plugins, now: now())
    {:ok, _} = SdmapCore.build(path, plugins)
    elements = Path.join(dir, "out/one/elements.txt")
    content = File.read!(elements)
    File.write!(elements, "changed\n")
    {:ok, _} = SdmapCore.acquire(path, plugins, now: fn -> ~U[2026-12-14 10:00:00Z] end)
    {:ok, _} = SdmapCore.build(path, plugins)
    assert File.read!(elements) == content
  end

  test "an output gets what it kept, for another map too, but not for other options",
       %{tmp_dir: dir} do
    Process.register(self(), :keeping_test)
    plugins = [Keeping | plugins()]
    out = Path.join(dir, "out/one")

    build = fn items, options ->
      source = %{"id" => "a", "type" => "fake", "mode" => "refreshed"}
      sources = [Map.put(source, "options", %{"items" => Map.new(items, &{&1, ""})})]
      output = %{"type" => "keeping", "path" => "out/one", "options" => options}
      path = write_config(dir, %{"sources" => sources, "outputs" => [output]})
      {:ok, _} = SdmapCore.acquire(path, plugins, now: now())
      assert {:ok, %{outputs: [^out]}} = SdmapCore.build(path, plugins)
      assert_received {:state, state}
      {state, tree(out)}
    end

    assert {nil, first} = build.(["p.Q"], %{})
    File.write!(Path.join(out, "stray.txt"), "x")
    assert {"[" <> _ = names, ^first} = build.(["p.Q"], %{})
    assert {^names, changed} = build.(["p.Q", "p.R"], %{})
    assert changed != first

    # Without the cache, nothing of it is read.
    File.rm_rf!(Path.join(dir, "sdmap/cache"))
    assert {nil, ^changed} = build.(["p.Q", "p.R"], %{})
    # Another state is not that of the last build.
    [file] = Path.wildcard(Path.join(dir, "sdmap/cache/output-*.state"))
    File.write!(file, File.read!(file) <> "x")
    File.write!(Path.join(out, "stray.txt"), "x")
    assert {nil, ^changed} = build.(["p.Q", "p.R"], %{})

    # One that fails with its state is asked again without.
    assert {nil, _} = build.(["p.Q", "p.R"], %{"fails" => true})
    File.write!(Path.join(out, "stray.txt"), "x")
    assert {_state, ^changed} = build.(["p.Q", "p.R"], %{"fails" => true})
    assert_received {:state, nil}
  end

  test "a broken entry counts as none, and clean removes the entries", %{tmp_dir: dir} do
    path = acquired(dir)
    {:ok, _} = SdmapCore.build(path, plugins())
    cache = Path.join(dir, "sdmap/cache")
    entries = cache |> File.ls!() |> Enum.filter(&OutputCache.entry_file?/1)
    assert length(entries) == 2

    for name <- entries, do: File.write!(Path.join(cache, name), "{not json")
    assert {:ok, %{kept: []}} = SdmapCore.build(path, plugins())
    assert {:ok, %{kept: [_, _]}} = SdmapCore.build(path, plugins())

    assert {:ok, _} = SdmapCore.clean(path)
    refute File.exists?(cache)
  end

  test "an entry records the files with their sizes and digests" do
    files = OutputCache.files([{"b.txt", ["x", "y"]}, {"a.txt", ""}])

    assert files == [
             %{
               path: "a.txt",
               size: 0,
               sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
             },
             %{
               path: "b.txt",
               size: 2,
               sha256: :crypto.hash(:sha256, "xy") |> Base.encode16(case: :lower)
             }
           ]
  end
end
