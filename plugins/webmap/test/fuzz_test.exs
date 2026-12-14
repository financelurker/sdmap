# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.FuzzTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmWebmap.Fuzz
  alias SdmWebmap.Fuzz.Browser

  test "the random numbers match xorshift32 of the first, JavaScript version" do
    # Values of the JavaScript xorshift32 for seed 7.
    {a, s} = Fuzz.next(7)
    {b, s} = Fuzz.next(s)
    {c, s} = Fuzz.next(s)
    assert_in_delta a, 0.00044065131805837154, 1.0e-15
    assert_in_delta b, 0.10952103300951421, 1.0e-15
    assert_in_delta c, 0.9038964069914073, 1.0e-15
    assert s == 3_882_205_507
  end

  property "random numbers stay in [0, 1) and states in 32 bits" do
    check all(seed <- integer(1..4_294_967_295)) do
      {r, s} = Fuzz.next(seed)
      assert r >= 0 and r < 1
      assert s in 0..4_294_967_295
    end
  end

  test "steps zoom out only when deep enough" do
    assert Fuzz.action(0.1, 5.0) == "wheel in"
    assert Fuzz.action(0.4, 0.5) == "wheel in"
    assert Fuzz.action(0.4, 1.5) == "wheel out"
    assert Fuzz.action(0.6, 0.0) == "pinch"
    assert Fuzz.action(0.7, 0.0) == "pan"
    assert Fuzz.action(0.8, 0.0) == "jump"
    assert Fuzz.action(0.87, 0.0) == "level"
    assert Fuzz.action(0.9, 0.0) == "view"
    assert Fuzz.action(0.95, 0.0) == "fit"
  end

  test "the report holds only numbers and step names" do
    frames =
      for {gap, action} <- [{16.7, "wheel in"}, {120.2, "pan"}, {51.0, nil}, {40.0, "fit"}],
          do: %{
            gap: gap,
            action: action,
            zoom: 2.25,
            boxes: 10,
            edges: 3,
            diagrams: 4,
            loading: 0
          }

    run = Fuzz.summary(7, frames, 0, 5)
    assert run.slower == %{20 => 3, 34 => 3, 50 => 2, 100 => 1}
    assert hd(run.slowest).gap == 120.2

    report = %{
      browser: "HeadlessChrome/1.2.3",
      sandbox: true,
      steps: 4,
      slowdown: 4,
      entries: 12,
      views: 2,
      runs: [run, %{seed: 21, error: :timeout}]
    }

    assert Fuzz.format(report) == """
           sdm diagnose map: HeadlessChrome/1.2.3, CPU slowdown 4, 4 steps per seed
           map: 12 search entries, 2 views
           frame times depend on the machine: compare runs on the same machine, not absolute values

           seed 7: 4 frames, 5 redraws, slower than 20 ms: 3, 34 ms: 3, 50 ms: 2, 100 ms: 1, slowest 120 ms, page errors: 0
                120 ms  pan        zoom   2.3 doublings over Fit, boxes 10, edges 3, diagrams 4, loading 0
                 51 ms  start      zoom   2.3 doublings over Fit, boxes 10, edges 3, diagrams 4, loading 0
                 40 ms  fit        zoom   2.3 doublings over Fit, boxes 10, edges 3, diagrams 4, loading 0
                 17 ms  wheel in   zoom   2.3 doublings over Fit, boxes 10, edges 3, diagrams 4, loading 0

           seed 21: failed (the browser did not answer in time)
           """
  end

  test "a browser without its sandbox is named in the report" do
    report = %{
      browser: "Chrome/1",
      sandbox: false,
      steps: 1,
      slowdown: 1,
      entries: nil,
      views: nil,
      runs: []
    }

    assert Fuzz.format(report) =~
             ~r/^sdm diagnose map: Chrome\/1 \(without sandbox\), CPU slowdown 1,/
  end

  @tag :tmp_dir
  test "a missing map is reported before any browser starts", %{tmp_dir: dir} do
    assert Fuzz.run(dir, browser: Path.join(dir, "none")) == {:error, :map_not_built}
  end

  @tag :tmp_dir
  test "the browser is found by option, else not at all", %{tmp_dir: dir} do
    exe = Path.join(dir, "chromium")
    File.write!(exe, "#!/bin/sh\n")
    assert Browser.find(exe) == {:error, :no_browser}
    File.chmod!(exe, 0o755)
    assert Browser.find(exe) == {:ok, exe}
    assert Browser.find(dir) == {:error, :no_browser}
  end

  test "the browser runs headless, offline of its own services, with a pipe" do
    flags = Browser.flags("/tmp/profile", false)
    assert "--headless" in flags
    assert "--remote-debugging-pipe" in flags
    assert "--user-data-dir=/tmp/profile" in flags
    assert "--disable-background-networking" in flags
    assert "--disable-renderer-backgrounding" in flags
    assert "--disable-ipc-flooding-protection" in flags
    refute "--no-sandbox" in flags
    refute Enum.any?(flags, &String.starts_with?(&1, "--remote-debugging-port"))
    assert "--no-sandbox" in Browser.flags("/tmp/profile", true)
  end
end
