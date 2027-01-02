# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamIo.AnalyzerTest do
  use ExUnit.Case, async: true

  import SdmapBeamIo.TestHelper

  alias SdmapBeamIo.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.{CanonicalJson, Contract}

  @golden Path.expand("golden/sample-release.jsonl", __DIR__)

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

  # Each link as {function, type, contract}, by keys.
  defp uses(input, c) do
    names = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})
    for l <- c.links, into: MapSet.new(), do: {names[l.from], l.type, names[l.to]}
  end

  setup_all do
    input = input()
    c = analyze(input)
    %{input: input, c: c, uses: uses(input, c)}
  end

  test "matches the golden file for the sample release", %{c: c} do
    actual = canonical(c)
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "Elixir and Erlang read and write files with constant paths", %{c: c, uses: u} do
    assert {"Greeter.Store#names/0", "reads", "file - /var/greeter/out/"} in u
    assert {"counter_server#load/0", "reads", "file - /var/counter/count.txt"} in u

    count = Enum.find(c.elements, &(&1.key == "file - /var/counter/count.txt"))
    assert count.type == "dataset"
    assert count.parent == Element.new("artifact", "app", "artifact").id
    assert count.layers == ["files"]

    assert count.attributes["contract"] ==
             SdmapSpec.Contract.attribute("data", "file", nil, "/var/counter/count.txt")
  end

  test "an interpolated file name stands for its folder with the name as a pattern", %{
    c: c,
    uses: u
  } do
    assert {"Greeter.Store#save/2", "writes", "file - /var/greeter/out/"} in u
    out = Enum.find(c.elements, &(&1.key == "file - /var/greeter/out/"))
    assert out.attributes["file"] == %{"path" => "/var/greeter/out/", "patterns" => ["{}.txt"]}
  end

  test "a path passed as a parameter is looked up in the callers; a computed part is {}", %{
    uses: u
  } do
    # load(dir) joins dir and greetings.txt; load_default/0 passes
    # /var/greeter, load_configured/0 what the environment gives.
    assert {"Greeter.Store#load/1", "reads", "file - /var/greeter/greetings.txt"} in u
    assert {"Greeter.Store#load/1", "reads", "file - {}/greetings.txt"} in u
    assert {"counter_server#save/1", "writes", "file - {}/count.txt"} in u
  end

  test "a path without a constant part is a warning, not a contract", %{c: c} do
    assert [warning] = c.diagnostics
    assert warning.code == :unresolved_file_path
    assert warning.severity == :warning
    assert warning.message =~ "Greeter.Store#read/1"
    assert warning.location["item"] == "lib/greeter-0.1.0/ebin/Elixir.Greeter.Store.beam"
    assert warning.location["element"] != nil
  end

  test "environment variables with a constant name are required, optional with a default", %{
    c: c,
    uses: u
  } do
    assert {"Greeter.Store#token/0", "requires", "env sample GREETER_API_TOKEN"} in u
    assert {"Greeter.Store#load_configured/0", "requires", "env sample GREETER_HOME"} in u
    assert {"counter_server#data_dir/0", "requires", "env sample COUNTER_DIR"} in u

    links = Map.new(c.links, &{&1.to, &1.attributes})
    by_key = Map.new(c.elements, &{&1.key, &1})

    assert links[by_key["env sample GREETER_HOME"].id] == %{"optional" => true}

    assert links[by_key["env sample COUNTER_DIR"].id] == %{}

    home = by_key["env sample GREETER_HOME"]
    assert home.type == "config_source"
    assert home.name == "GREETER_HOME"
    assert home.layers == ["config"]
    assert home.attributes["env"] == %{"name" => "GREETER_HOME"}

    assert home.attributes["contract"] ==
             SdmapSpec.Contract.attribute("configuration", "env", "sample", "GREETER_HOME")

    # Only names: a token is marked secret, no value is read.
    assert by_key["env sample GREETER_API_TOKEN"].attributes["secret"] == true
    refute Map.has_key?(home.attributes, "secret")
  end

  test "what the code names is no guess", %{c: c} do
    found = Enum.reject(c.links, &(&1.type == "exposes"))
    refute Enum.any?(found, &Map.has_key?(&1.attributes, "heuristic"))
  end

  describe "configuration" do
    defp properties(c),
      do: for(e <- c.elements, e.type == "config_property", into: %{}, do: {e.key, e})

    test "keys come from sys.config and runtime.exs, without values", %{c: c} do
      keys = properties(c)

      # sys.config: each key, and the entries of a keyword list one level
      # deep; runtime.exs: what it sets in the release's environment prod,
      # not in test. Module names are without Elixir.
      assert Enum.sort(Map.keys(keys)) == [
               "counter.start_value",
               "greeter.Greeter.Store.api_token",
               "greeter.Greeter.Store.dir",
               "greeter.default_name",
               "greeter.http.host",
               "greeter.http.port",
               "logger.level"
             ]

      store = keys["greeter.Greeter.Store.dir"]
      assert store.type == "config_property"
      assert store.name == "greeter.Greeter.Store.dir"
      assert store.parent == Element.new("artifact", "app", "artifact").id
      assert store.layers == ["config"]

      assert store.attributes == %{
               "defined_in" => ["releases/0.1.0/runtime.exs", "releases/0.1.0/sys.config"]
             }

      assert keys["greeter.default_name"].attributes == %{
               "defined_in" => ["releases/0.1.0/sys.config"]
             }

      # A token is secret, and required in prod: Env.fetch!/2 reads it
      # with System.fetch_env!/1 there.
      assert keys["greeter.Greeter.Store.api_token"].attributes == %{
               "defined_in" => ["releases/0.1.0/runtime.exs", "releases/0.1.0/sys.config"],
               "required" => ["prod"],
               "secret" => true
             }

      text = canonical(c)

      for value <- ["built-in-token", "dev-token", "world", "localhost"],
          do: refute(text =~ value)
    end

    test "a key binds and requires the variables its value reads; a condition only requires",
         %{c: c, uses: u} do
      assert {"greeter.Greeter.Store.api_token", "binds", "env sample GREETER_API_TOKEN"} in u
      assert {"greeter.Greeter.Store.api_token", "requires", "env sample GREETER_API_TOKEN"} in u
      assert {"greeter.http.port", "binds", "env sample GREETER_PORT"} in u
      assert {"greeter.http.port", "requires", "env sample GREETER_HTTP"} in u
      refute {"greeter.http.port", "binds", "env sample GREETER_HTTP"} in u
      assert {"counter.start_value", "binds", "env sample COUNTER_START"} in u

      attributes = fn from, type, to ->
        Enum.find_value(c.links, fn l ->
          names = Map.new(c.elements, &{&1.id, &1.key})
          if {names[l.from], l.type, names[l.to]} == {from, type, to}, do: l.attributes
        end)
      end

      assert attributes.(
               "greeter.Greeter.Store.api_token",
               "requires",
               "env sample GREETER_API_TOKEN"
             ) ==
               %{}

      assert attributes.("greeter.http.port", "requires", "env sample GREETER_PORT") ==
               %{"optional" => true}

      assert attributes.("greeter.http.port", "binds", "env sample GREETER_PORT") == %{}

      # A variable that only runtime.exs reads is a config_source too.
      port = Enum.find(c.elements, &(&1.key == "env sample GREETER_PORT"))
      assert port.type == "config_source"
    end

    test "functions read the key they name and the keys below it", %{uses: u} do
      assert {"Greeter.Hello#default_name/0", "reads_config", "greeter.default_name"} in u
      assert {"Greeter.Hello#http/0", "reads_config", "greeter.http.host"} in u
      assert {"Greeter.Hello#http/0", "reads_config", "greeter.http.port"} in u
      assert {"counter_server#start_value/0", "reads_config", "counter.start_value"} in u
    end

    test "a key that only code reads is a key; a variable that a secret key binds is secret" do
      runtime = """
      import Config
      config :greeter, :store, password: System.get_env("STORE_PASS")
      """

      c =
        analyze(
          input(%{"releases/0.1.0/runtime.exs" => runtime, "releases/0.1.0/sys.config" => "[]."})
        )

      keys = properties(c)

      assert keys["greeter.default_name"].attributes == %{}
      assert keys["greeter.store.password"].attributes["secret"] == true

      pass = Enum.find(c.elements, &(&1.key == "env sample STORE_PASS"))
      assert pass.attributes["secret"] == true
    end

    test "a configuration that cannot be read is a warning" do
      c =
        analyze(
          input(%{
            "releases/0.1.0/runtime.exs" => "config :a, (",
            "releases/0.1.0/sys.config" => "[{a"
          })
        )

      warnings = for d <- c.diagnostics, d.code == :unreadable_config, do: d.location["item"]
      assert warnings == ["releases/0.1.0/sys.config", "releases/0.1.0/runtime.exs"]

      assert Map.keys(properties(c)) |> Enum.sort() == [
               "counter.start_value",
               "greeter.default_name",
               "greeter.http"
             ]
    end
  end

  test "more than 64 paths, or a path of more than 1000 bytes, are cut with a warning", %{
    input: input
  } do
    reads = Enum.map_join(1..70, "\n", &~s{File.read("/many/#{&1}/a.txt")})
    long = String.duplicate("a", 600)

    input =
      with_module(input, "Limits", """
      defmodule Limits do
        def many do
          #{reads}
        end

        def long(x, y), do: File.read("/\#{x}/#{long}/\#{y}/#{long}")
      end
      """)

    c = analyze(input)
    names = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

    many = for l <- c.links, names[l.from] == "Limits#many/0", do: names[l.to]
    assert length(many) == 64
    refute Enum.any?(c.links, &(names[&1.from] == "Limits#long/2"))

    assert ["Limits#long/2", "Limits#many/0"] ==
             for(
               d <- c.diagnostics,
               d.code == :file_path_limit,
               do: names[d.location["element"]]
             )
             |> Enum.sort()
  end

  test "what only the compiler or Mix runs uses nothing of the release", %{input: input} do
    input =
      with_module(input, "Hooks", """
      defmodule Hooks do
        def __mix_recompile__?, do: load("lib/page.heex")
        def run, do: load("run.txt")
        def load(path), do: File.read(path)
      end
      """)

    compile_time = fn
      %{key: "Hooks#__mix_recompile__?/0"} = e -> put_in(e.attributes["compile_time"], true)
      e -> e
    end

    ids = Map.new(input.elements, &{&1.key, &1.id})

    calls =
      for f <- ["__mix_recompile__?/0", "run/0"],
          do: Link.new("calls", ids["Hooks#" <> f], ids["Hooks#load/1"], %{})

    for {elements, paths} <- [
          {input.elements, ["file - lib/page.heex", "file - run.txt"]},
          {Enum.map(input.elements, compile_time), ["file - run.txt"]}
        ] do
      input = %{input | elements: elements, links: input.links ++ calls}

      assert for({"Hooks#load/1", "reads", file} <- uses(input, analyze(input)), do: file)
             |> Enum.sort() == paths
    end
  end

  test "a path that is an option with a default is the default", %{input: input} do
    input =
      with_module(input, "Defaults", """
      defmodule Defaults do
        def load(opts), do: File.read(Keyword.get(opts, :config, "app.json"))
        def save(opts, text), do: File.write(Map.get(opts, :out, "/var/app/out.txt"), text)
        def find(opts), do: File.read(Keyword.get(opts, :config))
      end
      """)

    c = analyze(input)
    u = uses(input, c)

    assert {"Defaults#load/1", "reads", "file - app.json"} in u
    assert {"Defaults#save/2", "writes", "file - /var/app/out.txt"} in u

    # Without a default the option stays unknown.
    assert Enum.any?(c.diagnostics, &(&1.message =~ "Defaults#find/1"))
  end

  test "the commands of main/1 are cli operations, their options argument contracts", %{
    input: input
  } do
    input =
      with_module(input, "Tool", """
      defmodule Tool do
        def main(args), do: run(args)
        def run(["version"]), do: :ok
        def run(["remote" | rest]), do: remote(rest)

        def run(args) do
          case OptionParser.parse(args, strict: [config: :string, dry_run: :boolean]) do
            {_opts, ["sync"], []} -> :sync
            _ -> :error
          end
        end

        def remote(["add"]), do: :add
        def remote(["list"]), do: :list
        def remote(_), do: :error
      end
      """)

    c = analyze(input)
    u = uses(input, c)
    operations = for e <- c.elements, e.type == "operation", into: %{}, do: {e.name, e}

    assert operations |> Map.keys() |> Enum.sort() ==
             ["sample remote add", "sample remote list", "sample sync", "sample version"]

    sync = operations["sample sync"]
    assert sync.key == "cli sample sample sync"
    assert sync.layers == ["cli"]

    assert sync.attributes["contract"] ==
             Contract.attribute("call", "cli", "sample", "sample sync")

    assert sync.attributes["cli"] == %{
             "program" => "sample",
             "command" => ["sync"],
             "options" => ["--config", "--dry-run"]
           }

    assert {"Tool#run/1", "exposes", "cli sample sample sync"} in u
    assert {"Tool#run/1", "exposes", "cli sample sample version"} in u
    assert {"Tool#remote/1", "exposes", "cli sample sample remote add"} in u
    assert {"Tool#run/1", "requires", "argument sample dry-run"} in u

    dry_run = Enum.find(c.elements, &(&1.key == "argument sample dry-run"))
    assert dry_run.type == "config_source"
    assert dry_run.attributes["argument"] == %{"name" => "dry-run"}

    cli =
      for l <- c.links,
          l.type in ["exposes", "requires"],
          l.to in Enum.map(c.elements, & &1.id),
          do: l

    # Which function runs a command is a guess, not which options it gives the parser.
    assert cli != []
    for l <- cli, do: assert(is_map_key(l.attributes, "heuristic") == (l.type == "exposes"))
  end

  test "a command is exposed by the clause that runs it, with the calls of its branch", %{
    input: input
  } do
    input =
      with_module(input, "Dispatcher", """
      defmodule Dispatcher do
        def main(args) do
          case parse(args) do
            {:ok, command} -> command(command)
            :error -> 2
          end
        end

        def parse([c]) when c in ["build", "clean"], do: {:ok, c}
        def parse(_), do: :error

        def command("build"), do: build()
        def command("clean"), do: clean()

        def build, do: :built
        def clean, do: :cleaned
      end
      """)

    c = analyze(input)
    keys = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

    exposes =
      for l <- c.links,
          l.type == "exposes",
          do:
            {keys[l.from], keys[l.to],
             Map.new(l.attributes["calls"], fn {f, cs} -> {keys[f], Enum.map(cs, &keys[&1])} end)}

    assert Enum.sort(exposes) == [
             {"Dispatcher#command/1", "cli sample sample build",
              %{"Dispatcher#command/1" => ["Dispatcher#build/0"]}},
             {"Dispatcher#command/1", "cli sample sample clean",
              %{"Dispatcher#command/1" => ["Dispatcher#clean/0"]}}
           ]
  end

  test "a main/1 of Erlang/OTP or Elixir starts no program", %{input: input} do
    input = with_module(input, "OtpTool", "defmodule OtpTool, do: def(main([\"x\"]), do: :ok)")

    otp =
      Enum.map(input.elements, fn
        %Element{type: "library", key: "path:lib/limits-1.0.0"} = l ->
          put_in(l.attributes["otp"], true)

        e ->
          e
      end)

    assert Enum.any?(analyze(input).elements, &(&1.type == "operation"))
    refute Enum.any?(analyze(%{input | elements: otp}).elements, &(&1.type == "operation"))
  end

  test "a BEAM file that cannot be read is left out", %{input: input} do
    broken = with_module(input, "Broken", nil)
    assert canonical(analyze(broken)) == canonical(analyze(input))
  end

  test "the result does not depend on the order of the input", %{input: input, c: c} do
    shuffled = %{
      input
      | elements: Enum.shuffle(input.elements),
        links: Enum.shuffle(input.links)
    }

    assert canonical(analyze(shuffled)) == canonical(c)
  end

  # Where a function uses a file, the environment or the configuration, or
  # starts a program, or where a release has a configuration.
  test "applies only where there is something to find", %{input: input} do
    assert Analyzer.applies?(input)
    main = with_module(input, "MainTool", "defmodule MainTool, do: def(main(_), do: :ok)")

    only_main =
      for e <- main.elements, e.type != "function" or e.key == "MainTool#main/1" do
        if e.type == "function",
          do: update_in(e.attributes, &Map.delete(&1, "control_flow")),
          else: e
      end

    assert Analyzer.applies?(%{main | elements: only_main})

    no_code = %{input | elements: Enum.reject(input.elements, &(&1.type == "function"))}
    assert Analyzer.applies?(no_code)

    [source] = input.sources
    items = Enum.reject(source.items, &String.ends_with?(&1.key, ["sys.config", "runtime.exs"]))
    refute Analyzer.applies?(%{no_code | sources: [%{source | items: items}]})
  end

  test "a file carries the JSON schema that the option schemas names for its address", %{
    input: input
  } do
    library = Enum.find(input.elements, &(&1.type == "library"))

    type =
      Element.new("data_type", "app", "json_schema https://example.com/count.schema.json",
        name: "Count",
        parent: library.id,
        layers: ["json_schema"],
        attributes: %{"json_schema" => %{"kind" => "object", "fields" => []}}
      )

    schemas = %{
      "/var/counter/count.txt" => "https://example.com/count.schema.json",
      "/nowhere.json" => "https://example.com/count.schema.json",
      "/var/greeter/out/" => "https://example.com/missing.schema.json"
    }

    c =
      analyze(%{input | elements: input.elements ++ [type], options: %{"schemas" => schemas}})

    count = Enum.find(c.elements, &(&1.key == "file - /var/counter/count.txt"))

    assert for(l <- c.links, l.type == "carries", do: {l.from, l.to, l.attributes}) ==
             [{count.id, type.id, %{}}]

    assert for(
             d <- c.diagnostics,
             d.code in [:unknown_file, :unknown_schema],
             do: {d.code, d.location}
           ) ==
             [
               {:unknown_file, %{"option" => "/schemas/~1nowhere.json"}},
               {:unknown_schema, %{"option" => "/schemas/~1var~1greeter~1out~1"}}
             ]
  end

  test "has the option schemas" do
    assert Analyzer.validate_options(%{}) == :ok
    assert Analyzer.validate_options(%{"schemas" => %{"a.json" => "https://x/a"}}) == :ok
    assert {:error, [{"/depth", _}]} = Analyzer.validate_options(%{"depth" => 3})
    assert {:error, [{"/schemas", _}]} = Analyzer.validate_options(%{"schemas" => []})

    assert {:error, [{"/schemas/a~1b.json", _}]} =
             Analyzer.validate_options(%{"schemas" => %{"a/b.json" => ""}})
  end

  # Adds a module of an application of its own to the input, as the beam
  # analyzer would find it: compiled from `source`, or a broken BEAM file
  # if nil. Each of its functions calls `File.read/1` in the map's control
  # flow, so that it is read.
  defp with_module(input, name, source) do
    {binary, functions} =
      case source do
        nil ->
          {"not a BEAM file", [{"run", 0}]}

        source ->
          [{_, binary}] = Code.compile_string(source, "lib/limits.ex")
          {:ok, {_, [exports: exports]}} = :beam_lib.chunks(binary, [:exports])

          {binary,
           for({f, a} <- exports, f not in [:module_info, :__info__], do: {to_string(f), a})}
      end

    key = "lib/limits-1.0.0/ebin/Elixir.#{name}.beam"

    library =
      Element.new("library", "app", "path:lib/limits-1.0.0",
        attributes: %{"path" => "lib/limits-1.0.0"}
      )

    namespace = Element.new("namespace", "app", "limits/(default namespace)", parent: library.id)
    unit = Element.new("unit", "app", name, parent: namespace.id, layers: ["elixir"])

    flow = %{"nodes" => [%{"kind" => "call", "method" => "File#read/1"}]}

    elements =
      for {f, a} <- functions do
        Element.new("function", "app", "#{name}##{f}/#{a}",
          parent: unit.id,
          layers: ["elixir"],
          attributes: %{
            "kind" => "function",
            "name" => f,
            "arity" => a,
            "access" => ["public"],
            "control_flow" => flow
          }
        )
      end

    read = input.read

    %{
      input
      | elements: input.elements ++ [library, namespace, unit | elements],
        read: fn
          "app", ^key -> {:ok, binary}
          source, item -> read.(source, item)
        end
    }
  end
end
