# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliStepsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmapCli.Steps
  alias SdmapSdk.Diagnostic

  @plain %{details: false, color: false}

  doctest Steps

  test "a duration shows only the units it has, hours only when it took hours" do
    assert Steps.duration(0) == "0.0 s"
    assert Steps.duration(59_949) == "59.9 s"
    assert Steps.duration(60_000) == "1 min"
    assert Steps.duration(120_999) == "2 min"
    assert Steps.duration(3_600_000) == "1 h"
    assert Steps.duration(3_605_000) == "1 h 5 s"
    assert Steps.duration(90_061_000) == "25 h 1 min 1 s"
  end

  test "a warning names classes without their package and its place only with details" do
    d = %Diagnostic{
      severity: :warning,
      code: :unresolved_interceptor,
      message: "org.example.web.WebConfiguration: registers an interceptor; see a.properties",
      location: %{"analyzer" => "spring", "element" => String.duplicate("81e19abd", 8)}
    }

    assert Steps.block(d, @plain) ==
             "warning[unresolved_interceptor] WebConfiguration: registers an interceptor; " <>
               "see a.properties\n"

    assert Steps.block(d, %{@plain | details: true}) ==
             "warning[unresolved_interceptor] org.example.web.WebConfiguration: registers an " <>
               "interceptor; see a.properties\n" <>
               ~s(  analyzer "spring", element "81e19abd"\n)
  end

  test "an error always says where it comes from, with paths relative to here" do
    d = %Diagnostic{
      severity: :error,
      code: :unreadable,
      message: "cannot read the JAR",
      location: %{"source" => "messaging", "path" => Path.join(File.cwd!(), "m.jar")}
    }

    assert Steps.block(d, @plain) ==
             ~s(error[unreadable] cannot read the JAR\n  path "m.jar", source "messaging"\n)

    assert Steps.block(d, %{@plain | color: true}) =~ "\e[1;31merror[unreadable]\e[0m "
  end

  defp run_build(settings) do
    capture_io(:stderr, fn ->
      steps =
        Steps.start(
          Map.merge(%{progress: true, color: false, details: false, width: 100}, settings),
          "none"
        )

      report = Steps.progress(steps)
      :ok = Steps.building(steps)
      report.({:cache, :keyed})
      report.({:cache, :miss})
      report.({:analyzers, 3})
      report.({:analyzer, "jar", :started})
      report.({:analyzer, "jar", {:progress, 0, 2, "sources"}})

      for done <- 1..10,
          do: report.({:analyzer, "jar", {:progress, "app", done, 10, "classes"}})

      report.({:analyzer, "jar", {:progress, 1, 2, "sources"}})
      report.({:analyzer, "jar", {:done, []}})
      report.({:map, :started})
      for done <- 0..5, do: report.({:map, {:checking, done, 5}})
      report.({:map, {:built, 3, 2, []}})
      report.({:outputs, 1})
      report.({:output, "/tmp/out", :started})
      for done <- 0..4, do: report.({:output, "/tmp/out", {:progress, done, 4, "steps"}})
      report.({:output, "/tmp/out", :written})
      assert Steps.built(steps, {:ok, %{diagnostics: [], outputs: ["/x/out"], kept: []}}) == 0
      assert Steps.finish(steps, 0) == 0
    end)
  end

  test "in a terminal, progress is drawn below the steps and overwritten without flicker" do
    err = run_build(%{interval: 0})

    # The cursor is hidden while progress is shown.
    assert String.starts_with?(err, "\e[?25l")
    assert String.ends_with?(err, "\e[?25h")
    assert err =~ ~r/    Checking     █{15}░{15}  1\/2 steps  map cache  \d+\.\d s/u
    assert err =~ ~r/   Analyzing     ░{30}  0\/3 analyzers  jar  \d+\.\d s/u
    assert err =~ ~r/    Building     █{18}░{12}  3\/5 elements and links  \d+\.\d s/u
    assert err =~ ~r/     Writing     ░{30}  0\/1 outputs  \/tmp\/out  \d+\.\d s/u

    # Work inside a step shows as a tree below it: the analyzer with its
    # sources and the source with its classes; the output with its steps.
    assert err =~
             ~r/   Analyzing     ░{30}  0\/3 analyzers  \d+\.\d s\e\[K\n    └ jar        █{15}░{15}  1\/2 sources\e\[K\n      └ app      █{30}  10\/10 classes/u

    assert err =~
             ~r/     Writing     ░{30}  0\/1 outputs  \d+\.\d s\e\[K\n      └ \/tmp\/out █{15}░{15}  2\/4 steps/u

    # Every line of the display is a bar.
    progress =
      for draw <- String.split(err, ["\r", "\e[1A"]),
          line <- String.split(draw, "\n"),
          String.contains?(line, "\e[K"),
          do: String.replace(line, ~r/\e\[[0-9;?]*[A-Za-z]/, "")

    assert progress != []
    assert Enum.all?(progress, &(&1 =~ ~r/^ *(└ )?\S+ +[█░]{30}  \d+\/\d+ \S/u))

    # A line replaces the display in the same write that erases it, and the
    # display is redrawn over itself: nothing is erased on its own. An
    # unchanged display is not drawn again.
    refute err =~ ~r/\r(\e\[\d+A)?\e\[J(\r|\e\[\d|\e\[[JK]|$)/
    draws = String.split(err, "\r")
    refute Enum.any?(Enum.chunk_every(draws, 2, 1, :discard), fn [a, b] -> a == b end)

    # On the screen, only the lines of the steps remain.
    assert [
             "    Analyzed 1 analyzer in " <> _,
             "       Built map, 3 elements, 2 links in " <> _,
             "       Wrote " <> _,
             "",
             "    Finished in " <> _,
             ""
           ] = screen(err)
  end

  test "progress is drawn at most once per interval" do
    err = run_build(%{interval: 60_000})
    assert length(Regex.scan(~r/classes/, err)) <= 1
    assert ["    Analyzed 1 analyzer in " <> _ | _] = screen(err)
  end

  # What a terminal shows: "\r" goes to the first column, "\e[nA" n lines
  # up, "\e[K" erases the rest of the line and "\e[J" also all lines below.
  defp screen(text) do
    ~r/\r|\e\[\d+A|\e\[K|\e\[J|\n/
    |> Regex.split(String.replace(text, ~r/\e\[\?25[lh]/, ""), include_captures: true)
    |> Enum.reduce({[""], 0, 0}, fn
      "\r", {lines, row, _col} ->
        {lines, row, 0}

      "\e[K", {lines, row, col} ->
        {List.update_at(lines, row, &String.slice(&1, 0, col)), row, col}

      "\e[J", {lines, row, col} ->
        {lines |> Enum.take(row + 1) |> List.update_at(row, &String.slice(&1, 0, col)), row, col}

      "\n", {lines, row, _col} ->
        {if(row + 1 == length(lines), do: lines ++ [""], else: lines), row + 1, 0}

      "\e[" <> up, {lines, row, col} ->
        {lines, row - String.to_integer(String.trim_trailing(up, "A")), col}

      part, {lines, row, col} ->
        line = Enum.at(lines, row)

        new =
          String.slice(String.pad_trailing(line, col), 0, col) <>
            part <> String.slice(line, (col + String.length(part))..-1//1)

        {List.replace_at(lines, row, new), row, col + String.length(part)}
    end)
    |> elem(0)
  end
end
