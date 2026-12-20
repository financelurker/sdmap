# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCliStepsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmCli.Steps
  alias SdmSdk.Diagnostic

  @plain %{details: false, color: false}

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

  test "in a terminal, progress is drawn below the steps and cleared before each line" do
    err =
      capture_io(:stderr, fn ->
        steps = Steps.start(%{progress: true, color: false, details: false, width: 80}, "none")
        report = Steps.progress(steps)
        :ok = Steps.building(steps)
        report.({:cache, :miss})
        report.({:analyzer, "jar", :started})
        report.({:analyzer, "jar", {:progress, 5, 10, "classes"}})
        report.({:analyzer, "jar", {:done, []}})
        report.({:map, :started})
        report.({:map, {:built, 3, 2, []}})
        report.({:outputs, 1})
        report.({:output, "/tmp/out", :started})
        report.({:output, "/tmp/out", :written})
        assert Steps.built(steps, {:ok, %{diagnostics: [], outputs: ["/x/out"], kept: []}}) == 0
        assert Steps.finish(steps, 0) == 0
      end)

    assert err =~ ~r/   Analyzing jar  0 done, \d+\.\d s/
    assert err =~ ~r/         jar █{10}░{10}  5\/10 classes/u
    assert err =~ ~r/     Writing ░{20}  0\/1 outputs  \/tmp\/out/u
    assert err =~ ~r/\r\e\[K\e\[1A\e\[K    Analyzed 1 analyzer in /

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

  # What a terminal shows: "\r\e[K" clears the line, "\e[1A\e[K" goes up
  # a line and clears it.
  defp screen(text) do
    ~r/\r\e\[K|\e\[1A\e\[K|\n/
    |> Regex.split(text, include_captures: true)
    |> Enum.reduce([""], fn
      "\r\e[K", [_ | done] -> ["" | done]
      "\e[1A\e[K", [_ | done] -> ["" | tl(done)]
      "\n", lines -> ["" | lines]
      part, [line | done] -> [line <> part | done]
    end)
    |> Enum.reverse()
  end
end
