# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.WordsTest do
  use ExUnit.Case, async: true

  import Bitwise, only: [<<<: 2]

  alias SdmapBeam.{Atoms, Chunks, Code, Words}

  @source ~S'''
  defmodule SdmapBeamWordsTest.Cli do
    def main(args), do: dispatch(args)

    defp dispatch(["--help" | _]), do: :help
    defp dispatch(["help"]), do: :help
    defp dispatch(["remote" | rest]), do: remote(rest)
    defp dispatch(["exec", _program | rest]), do: other(rest)
    defp dispatch(args), do: parse(args)

    defp parse(args) do
      case OptionParser.parse(args, strict: options("build")) do
        {opts, ["build"], []} -> {:build, opts}
        {_opts, [c], []} when c in ["start", "stop"] -> c
        {_opts, [c], []} -> if c in commands(), do: c, else: :error
        _ -> :error
      end
    end

    defp remote(["add", name]), do: {:add, name}
    defp remote(["list"]), do: :list
    defp remote(_), do: :error

    defp other(["x"]), do: :x
    defp other(_), do: :error

    defp options("build"), do: [config: :string, no_cache: :boolean]
    defp options(_), do: []

    def commands, do: ~w(clean version)
  end
  '''

  @tool ~S'''
  defmodule SdmapBeamWordsTest.Tool do
    def main(args) do
      case parse(args) do
        {:ok, command, opts} -> command(command, opts)
        {:ok, {"query", query}} -> answer(query)
        :error -> 2
      end
    end

    defp parse(["sync" | _]), do: {:ok, "sync", []}

    defp parse(["query", c]) when c in ["find", "show"],
      do: {:ok, {"query", %{command: c, limit: 5}}}

    defp parse(args) do
      case OptionParser.parse(args, strict: [dry_run: :boolean]) do
        {opts, [c], []} when c in ["build", "clean"] -> {:ok, c, opts}
        _ -> :error
      end
    end

    defp command("build", opts), do: steps(opts, fn -> build(opts) end)
    defp command("clean", _opts), do: clean()
    defp command("sync", _opts), do: IO.puts("sync")

    defp answer(query), do: query |> Map.merge(%{view: nil}) |> respond() |> render(query)

    defp respond(%{command: "find"}), do: find()
    defp respond(%{command: "show"} = query), do: show(query)

    defp render(result, %{command: "show"}), do: IO.inspect(result)
    defp render(result, _query), do: result

    defp steps(_opts, fun), do: fun.()
    defp build(_opts), do: :built
    defp clean, do: :cleaned
    defp find, do: :found
    defp show(_query), do: :shown
  end
  '''

  setup_all do
    %{program: program(@source), tool: program(@tool)}
  end

  defp program(source) do
    [{_, binary}] = Elixir.Code.compile_string(source, "lib/cli.ex")
    {:ok, chunks} = Chunks.read(binary)
    {:ok, atoms} = Atoms.read(chunks)
    {:ok, program} = Code.program(chunks, atoms)
    program
  end

  @none &__MODULE__.none/1

  def none(_module), do: nil

  # Walks main/1 and every function it passes words to; the commands and
  # parsers of all of them.
  defp follow(program) do
    r = Words.walk(program, {"main", 1}, [Words.argv()], @none)
    strip = &Map.delete(&1, :at)
    {r.commands |> Enum.map(strip) |> Enum.uniq(), r.parsers |> Enum.map(strip) |> Enum.uniq()}
  end

  test "commands are the words compared with texts, in patterns, comparisons and lists", %{
    program: program
  } do
    {commands, _parsers} = follow(program)
    words = commands |> Enum.map(& &1.words) |> Enum.uniq() |> Enum.sort()

    assert words == [
             ["build"],
             ["clean"],
             ["exec"],
             ["help"],
             ["remote"],
             ["remote", "add"],
             ["remote", "list"],
             ["start"],
             ["stop"],
             ["version"]
           ]
  end

  test "words after OptionParser carry its options, written as on the command line", %{
    program: program
  } do
    {commands, parsers} = follow(program)
    build = Enum.find(commands, &(&1.words == ["build"]))
    assert build.options == ["--config", "--no-cache"]
    assert Enum.find(commands, &(&1.words == ["help"])).options == []
    assert parsers == [%{words: [], options: ["--config", "--no-cache"]}]
  end

  test "an option and a word after one the code does not compare are no commands", %{
    program: program
  } do
    {commands, _parsers} = follow(program)
    refute Enum.any?(commands, &(&1.words in [["--help"], ["exec", "x"]]))
  end

  test "a call with constant arguments gives the options it returns", %{program: program} do
    %{parsers: [parser]} = Words.walk(program, {"parse", 1}, [Words.argv()], @none)
    assert parser.options == ["--config", "--no-cache"]
    assert parser.at == {"Elixir.SdmapBeamWordsTest.Cli", {"parse", 1}}
  end

  test "a command word followed through results, tuples, maps and funs to where it runs", %{
    tool: tool
  } do
    r = Words.walk(tool, {"main", 1}, [Words.argv()], @none)

    name = fn {_module, {name, arity}} -> "#{name}/#{arity}" end

    runs =
      for run <- r.runs,
          do:
            {Enum.join(run.words, " "), name.(run.at),
             Map.new(run.calls, fn {f, calls} -> {name.(f), Enum.map(calls, name)} end)}

    assert {"build", "command/2",
            %{
              "command/2" => ["-command/2-fun-0-/1", "steps/2"],
              "steps/2" => ["-command/2-fun-0-/1"],
              "-command/2-fun-0-/1" => ["build/1"]
            }} in runs

    assert {"clean", "command/2", %{"command/2" => ["clean/0"]}} in runs
    assert {"sync", "command/2", %{"command/2" => ["puts/1"]}} in runs
    assert {"query find", "respond/1", %{"respond/1" => ["find/0"]}} in runs

    # Dispatched in two functions: runs from the one that calls both, and
    # each takes its branch for the command.
    assert {"query show", "answer/1",
            %{
              "answer/1" => ["render/2", "respond/1"],
              "render/2" => ["inspect/1"],
              "respond/1" => ["show/1"]
            }} in runs

    refute r.truncated
  end

  test "odd operands and huge sizes in a file give no command and do not raise" do
    word = [{65, [{3, 0}, {3, 1}, {3, 2}]}, {166, [{5, 9}, {3, 1}, {0, 3}, {3, 1}]}]

    code =
      [{1, [{0, 1}]}] ++
        word ++
        [
          {182, [{5, 9}, {3, 1}, {:list, [{2, 1}, {0, 1}, {0, 1 <<< 40}, {0, 1}]}]},
          {182, [{5, 9}, {3, 1}, {:atom, :odd}]},
          {59, [{3, 1}, {5, 9}, {0, 3}]},
          {4, [{0, 1}, {0, 7}]},
          {7, [{0, 2}, {0, 99}]},
          {43, [{5, 9}, {3, 1}, {:literal, 99}]},
          {19, []}
        ]

    program = %{
      functions: %{{"main", 1} => code},
      labels: %{1 => {"main", 1}},
      imports: {},
      funs: {},
      atoms: {"odd", "=:="},
      literals: {}
    }

    assert %{commands: [], runs: [], truncated: false} =
             Words.walk(program, {"main", 1}, [Words.argv()], @none)
  end

  test "a function the module does not have gives nil", %{program: program} do
    assert Words.walk(program, {"nothing", 0}, [], @none) == nil
  end
end
