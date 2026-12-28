# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliHelpTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias SdmapCli.Help

  @readme Path.expand("../README.md", __DIR__)
  @topics [:overview | SdmapCli.commands()]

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

  defp plain(width), do: %{width: width, color: false}

  test "no space stands within a parenthesis" do
    for topic <- @topics, do: refute(Help.render(topic, plain(100)) =~ ~r/\( | \)/)
  end

  # Examples are shell commands to copy; they are never wrapped.
  test "no line but an example is wider than the layout, at any width" do
    for topic <- @topics, width <- [40, 57, 80, 100, 160, 250] do
      [text | _] = topic |> Help.render(plain(width)) |> String.split("\nExamples\n")

      for line <- String.split(text, "\n") do
        assert String.length(line) <= width, "#{inspect(topic)} at #{width}: #{line}"
        refute String.ends_with?(line, " "), "#{inspect(topic)} at #{width}: #{line}"
      end
    end
  end

  test "the overview names every command once, in groups" do
    text = Help.render(:overview, plain(80))

    for command <- SdmapCli.commands() do
      assert length(Regex.scan(~r/^  #{command} +\S/m, text)) == 1, command
    end

    assert text =~ ~r/Build the map\n(.|\n)*Use the map\n(.|\n)*Check and maintain\n/
    assert text =~ "Exit codes"
  end

  test "a wide terminal puts every usage and option on one line" do
    for command <- SdmapCli.commands() do
      text = Help.render(command, plain(160))
      [usage | _] = String.split(text, "\n\n")
      assert length(String.split(usage, "\n")) == length(String.split(usage, "sdmap ")) - 1

      for line <- String.split(text, "\n"), line =~ ~r/^  -/ do
        assert line =~ ~r/^  \S.*\S   +\S/, "#{command}: #{line}"
      end
    end
  end

  test "paragraphs stop at 100 columns, tables use the full width" do
    text = Help.render("query", plain(250))
    lines = String.split(text, "\n")
    refute Enum.any?(lines, &(not String.starts_with?(&1, " ") and String.length(&1) > 100))
    assert Enum.any?(lines, &(String.length(&1) > 100))
  end

  test "the help lists exactly the options each command accepts" do
    for command <- SdmapCli.commands() -- ["update", "help", "version"] do
      accepted =
        for {name, _} <- SdmapCli.strict(command),
            do: "--" <> String.replace(to_string(name), "_", "-")

      listed = Help.options(command) -- ["-h", "--help"]
      assert Enum.sort(listed) == Enum.sort(accepted), command
    end
  end

  test "colors use only the standard ANSI styles and nothing else changes" do
    for topic <- @topics do
      colored = Help.render(topic, %{width: 80, color: true})
      assert colored =~ "\e["
      assert String.replace(colored, ~r/\e\[[0-9;]*m/, "") == Help.render(topic, plain(80))

      for [code] <- Regex.scan(~r/\e\[[0-9;]*m/, colored),
          do: assert(code in ~w(\e[0m \e[1;32m \e[1;36m \e[36m \e[2m \e[1;31m))
    end
  end

  test "help, --help and -h print the help, and the command does not run" do
    assert {0, overview, ""} = run(["help"])
    assert overview =~ "Usage: sdmap <command> [options]"
    assert {0, ^overview, ""} = run([])
    assert {0, ^overview, ""} = run(["--help"])
    assert {0, ^overview, ""} = run(["-h"])
    refute overview =~ "\e["

    assert {0, query, ""} = run(["help", "query"])
    assert query =~ "Usage: sdmap query find TERM [options]"
    assert {0, ^query, ""} = run(["query", "--help"])
    assert {0, ^query, ""} = run(["query", "links", "x", "-h"])

    # Without --help this would fail on the missing configuration.
    assert {0, build, ""} = run(["build", "--config", "missing.json", "--help"])
    assert build =~ "Usage: sdmap build MAP... [options]"
    refute File.exists?("missing.json")
  end

  test "usage errors are short and point to the help" do
    assert {2, "", err} = run(["query", "links"])

    assert err ==
             "error: query links needs exactly one ELEMENT\n\n" <>
               "Usage: sdmap query find TERM [options]\n" <>
               "       sdmap query show ELEMENT [options]\n" <>
               "       sdmap query links ELEMENT [options]\n" <>
               "       sdmap query entries [options]\n" <>
               "       sdmap query chain ELEMENT [options]\n" <>
               "       sdmap query impact ELEMENT [options]\n" <>
               "       sdmap query path FROM TO [options]\n" <>
               "       sdmap query aspects ELEMENT [options]\n" <>
               "       sdmap query views [options]\n" <>
               "       sdmap query similar ELEMENT [options]\n" <>
               "       sdmap query family ELEMENT [options]\n" <>
               "       sdmap query complete WORD [options]\n" <>
               "Run sdmap help query for its options.\n"

    assert {2, "", err} = run(["frobnicate"])
    assert err =~ "error: unknown command or extra arguments: frobnicate\n"
    assert err =~ "Run sdmap help for the commands.\n"
    refute err =~ "Usage:"

    assert {2, "", err} = run(["help", "nope"])
    assert err =~ "error: unknown command: nope\n"
    assert {2, "", _} = run(["help", "query", "find"])
  end

  test "the commands in the README are the overview at 80 columns" do
    readme = File.read!(@readme)
    [_, block] = Regex.run(~r/```text\n(sdmap builds a map.*?)```/s, readme)
    assert block == Help.render(:overview, plain(80))
  end

  test "the layout comes from COLUMNS without a terminal, and has no colors" do
    # Tests run with a StringIO as standard output, which is no terminal.
    capture_io(fn ->
      previous = System.get_env("COLUMNS")

      try do
        System.put_env("COLUMNS", "132")
        assert Help.terminal(:stdio) == %{width: 132, color: false}
        System.put_env("COLUMNS", "12")
        assert Help.terminal(:stdio) == %{width: 40, color: false}
        System.put_env("COLUMNS", "wide")
        assert Help.terminal(:stdio) == %{width: 80, color: false}
      after
        if previous, do: System.put_env("COLUMNS", previous), else: System.delete_env("COLUMNS")
      end
    end)
  end
end
