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

  setup_all do
    [{_, binary}] = Elixir.Code.compile_string(@source, "lib/cli.ex")
    {:ok, chunks} = Chunks.read(binary)
    {:ok, atoms} = Atoms.read(chunks)
    {:ok, program} = Code.program(chunks, atoms)
    %{program: program}
  end

  # Walks main/1 and every function it passes words to, as an analyzer
  # does; the commands and parsers of all of them.
  defp follow(program) do
    follow(program, [{{"main", 1}, [Words.argv()]}], MapSet.new(), [], [])
  end

  defp follow(_program, [], _seen, commands, parsers),
    do: {Enum.sort(commands), Enum.sort(parsers)}

  defp follow(program, [{function, args} = item | queue], seen, commands, parsers) do
    if MapSet.member?(seen, item) do
      follow(program, queue, seen, commands, parsers)
    else
      r = Words.walk(program, function, args, evaluate(program))
      next = for %{call: {:local, n, a}, arguments: args} <- r.calls, do: {{n, a}, args}

      follow(
        program,
        queue ++ next,
        MapSet.put(seen, item),
        commands ++ r.commands,
        parsers ++ r.parsers
      )
    end
  end

  defp evaluate(program) do
    fn
      {:local, name, arity}, args ->
        consts = Enum.map(args, &Words.constant/1)

        case Words.walk(program, {name, arity}, consts, evaluate(program)) do
          %{returns: [value]} -> Words.constant_of(value)
          _ -> :error
        end

      _call, _args ->
        :error
    end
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

  test "a call with constant arguments returns its constant", %{program: program} do
    walked = Words.walk(program, {"options", 1}, [Words.constant("build")], fn _, _ -> :error end)
    assert {:ok, [_, _]} = walked.returns |> List.first() |> Words.constant_of()

    assert %{returns: [_]} =
             Words.walk(program, {"commands", 0}, [], fn _, _ -> :error end)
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
      atoms: {"=:="},
      literals: {}
    }

    assert %{commands: [], truncated: false} =
             Words.walk(program, {"main", 1}, [Words.argv()], fn _, _ -> :error end)
  end

  test "a function the module does not have gives nil", %{program: program} do
    assert Words.walk(program, {"nothing", 0}, [], fn _, _ -> :error end) == nil
  end
end
