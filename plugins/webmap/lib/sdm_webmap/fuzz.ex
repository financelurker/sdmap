# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.Fuzz do
  @moduledoc """
  Drives the UML view of a built web map along random but repeatable paths
  and measures how smooth it stays: the gaps between animation frames, how
  many frames were slower than 20 ms (one frame missed at 60 Hz), 34, 50
  and 100 ms, how often the view was redrawn, and the slowest frames
  with what was drawn at the time. The CLI runs it as `sdm diagnose map`.

  A path is a number of steps, each one of: zoom in or out with the mouse
  wheel, pinch (wheel with Ctrl), pan (drag), jump to a search entry, switch
  the level of a box that is drawn or of all boxes of a kind (see
  `SdmUml.Layout.Box`), switch to one of the map's views, or Fit. A seed picks the steps, the places and the
  amounts, so the same seed walks the same path on every machine. Mouse
  input goes through the browser's input pipeline like a real mouse
  (`SdmWebmap.Fuzz.Browser`).

  ## What the report holds

  Only numbers and the names of the steps above: no names, keys, text or
  paths of the map, no messages from the page (they could quote it) and
  nothing about the machine but the browser's version. So the output of
  `format/1` can be passed on from a confidential project. Nothing goes
  over the network: the page is offline and the map is read from disk.

  Frame times depend on the machine, on the CPU slowdown and on the
  headless browser, which draws without a GPU in a container. Compare runs
  on the same machine (before and after a change, one seed against
  another), not absolute values. This is a diagnostic, not part of the
  build, and its numbers are not deterministic.
  """

  import Bitwise

  alias SdmWebmap.Fuzz.Browser

  @actions ["wheel in", "wheel out", "pinch", "pan", "jump", "level", "view", "fit"]

  # How often each step is taken: a random number below the bound picks it,
  # Fit takes the rest. Zooming out waits until the view is deep enough.
  @shares [
    {0.35, "wheel in"},
    {0.55, :wheel_out},
    {0.65, "pinch"},
    {0.77, "pan"},
    {0.85, "jump"},
    {0.90, "level"},
    {0.95, "view"}
  ]

  @typedoc "One measured animation frame."
  @type frame :: %{
          gap: float(),
          action: String.t() | nil,
          zoom: float(),
          boxes: non_neg_integer(),
          edges: non_neg_integer(),
          diagrams: non_neg_integer(),
          loading: non_neg_integer()
        }

  @typedoc """
  The result of one seed: `zoom` of each slowest frame is in doublings over
  the zoom of Fit.
  """
  @type run ::
          %{
            seed: pos_integer(),
            frames: non_neg_integer(),
            slower: %{
              20 => non_neg_integer(),
              34 => non_neg_integer(),
              50 => non_neg_integer(),
              100 => non_neg_integer()
            },
            redraws: non_neg_integer(),
            slowest: [frame()],
            page_errors: non_neg_integer()
          }
          | %{seed: pos_integer(), error: Browser.reason()}

  @typedoc "The whole report."
  @type report :: %{
          browser: String.t(),
          sandbox: boolean(),
          steps: pos_integer(),
          slowdown: pos_integer(),
          entries: non_neg_integer() | nil,
          views: non_neg_integer() | nil,
          runs: [run()]
        }

  @typedoc "Options of `run/2`."
  @type option ::
          {:seeds, [pos_integer()]}
          | {:steps, pos_integer()}
          | {:slowdown, pos_integer()}
          | {:browser, Path.t() | nil}

  @doc "The seeds used when none are given."
  @spec default_seeds() :: [pos_integer()]
  def default_seeds, do: [7, 21, 42]

  @doc """
  Fuzzes the web map in `map_dir` (the folder with `index.html`) once per
  seed, each time in a fresh page of one browser.

  Options: `:seeds` (default `default_seeds/0`), `:steps` per seed (default
  60), `:slowdown` of the CPU (default 4; 1 is none) and `:browser`, the
  path of the browser (see `SdmWebmap.Fuzz.Browser.find/1`).

  Returns `{:error, reason}` if nothing could be measured: `:map_not_built`,
  or a reason of `SdmWebmap.Fuzz.Browser`. A seed that fails on its own
  shows up in the report with its `error`.
  """
  @spec run(Path.t(), [option()]) :: {:ok, report()} | {:error, :map_not_built | Browser.reason()}
  def run(map_dir, opts \\ []) do
    index = Path.join(Path.expand(map_dir), "index.html")
    steps = Keyword.get(opts, :steps, 60)
    slowdown = Keyword.get(opts, :slowdown, 4)

    with true <- File.regular?(index) || {:error, :map_not_built},
         {:ok, executable} <- Browser.find(opts[:browser]),
         {:ok, browser} <- Browser.start(executable) do
      try do
        {:ok, product, browser} = ok_version(Browser.version(browser))

        {runs, {_browser, info}} =
          Enum.map_reduce(Keyword.get(opts, :seeds, default_seeds()), {browser, nil}, fn seed,
                                                                                         {b, info} ->
            {run, b, run_info} = run_seed(b, index, seed, steps, slowdown)
            {run, {b, info || run_info}}
          end)

        {:ok,
         %{
           browser: product,
           sandbox: Browser.sandbox?(browser),
           steps: steps,
           slowdown: slowdown,
           entries: info && info.entries,
           views: info && info.views,
           runs: runs
         }}
      after
        Browser.stop(browser)
      end
    end
  end

  defp ok_version({:ok, product, browser}), do: {:ok, product, browser}
  defp ok_version({:error, _, browser}), do: {:ok, "unknown", browser}

  defp run_seed(browser, index, seed, steps, slowdown) do
    browser = ok!(Browser.open_page(browser))

    try do
      {run, browser, info} = measure(browser, index, seed, steps, slowdown)
      {run, Browser.close_page(browser), info}
    catch
      {:fuzz, reason, browser} -> {%{seed: seed, error: reason}, Browser.close_page(browser), nil}
    end
  catch
    {:fuzz, reason, browser} -> {%{seed: seed, error: reason}, browser, nil}
  end

  # Errors in a run are thrown as {:fuzz, reason, browser}.
  defp ok!({:ok, browser}), do: browser
  defp ok!({:error, reason, browser}), do: throw({:fuzz, reason, browser})

  defp value!({:ok, value, browser}), do: {value, browser}
  defp value!({:error, reason, browser}), do: throw({:fuzz, reason, browser})

  @error_counter """
  window.__sdmErrors = 0;
  addEventListener("error", function () { window.__sdmErrors++; });
  addEventListener("unhandledrejection", function () { window.__sdmErrors++; });
  """

  # Records every animation frame: the gap to the one before and what was
  # drawn. Arrays, not objects, to keep the transfer small.
  @recorder """
  (function () {
    window.__frames = [];
    var last = performance.now();
    (function frame(t) {
      var s = SDM_UML.stats();
      window.__frames.push([t - last, window.__action || null, s.camera.k, s.boxes, s.edges, s.diagrams, s.loading]);
      last = t;
      requestAnimationFrame(frame);
    })(performance.now());
    return true;
  })()
  """

  defp measure(browser, index, seed, steps, slowdown) do
    {_, browser} =
      value!(
        Browser.page_call(browser, "Page.addScriptToEvaluateOnNewDocument", %{
          "source" => @error_counter
        })
      )

    browser =
      if slowdown > 1 do
        {_, b} =
          value!(
            Browser.page_call(browser, "Emulation.setCPUThrottlingRate", %{"rate" => slowdown})
          )

        b
      else
        browser
      end

    {_, browser} =
      value!(Browser.page_call(browser, "Page.navigate", %{"url" => file_url(index)}))

    browser =
      ok!(Browser.wait_for(browser, "window.SDM_UML && SDM_UML.stats().frame > 0", 120_000))

    browser = ok!(Browser.wait_for(browser, "SDM_UML.stats().loading === 0", 120_000))
    {_, browser} = value!(Browser.eval(browser, "SDM_UML.loadSearch(), true"))
    browser = ok!(Browser.wait_for(browser, "SDM_UML.searchIndex() !== null", 120_000))
    {entries, browser} = value!(Browser.eval(browser, "SDM_UML.searchIndex().entries.length"))

    {views, browser} =
      value!(Browser.eval(browser, "document.querySelectorAll('#uml-view-select option').length"))

    {[sx, sy, sw, sh], browser} =
      value!(
        Browser.eval(
          browser,
          "(function () { var r = document.getElementById('uml').getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; })()"
        )
      )

    {fit, browser} = value!(Browser.eval(browser, "SDM_UML.stats().camera.k"))
    {first, browser} = value!(Browser.eval(browser, "SDM_UML.stats().frame"))
    {_, browser} = value!(Browser.eval(browser, @recorder))

    ctx = %{stage: {sx, sy, sw, sh}, fit: fit, entries: entries, views: views}
    rnd = start_seed(seed)

    {browser, _rnd, _ctx} =
      Enum.reduce(1..steps//1, {browser, rnd, ctx}, fn _, {b, rnd, ctx} -> step(b, rnd, ctx) end)

    Process.sleep(1500)

    {raw, browser} = value!(Browser.eval(browser, "window.__frames"))
    {errors, browser} = value!(Browser.eval(browser, "window.__sdmErrors"))
    {last, browser} = value!(Browser.eval(browser, "SDM_UML.stats().frame"))
    frames = Enum.map(raw, &frame(&1, fit))

    {summary(seed, frames, errors, last - first), browser, %{entries: entries, views: views}}
  end

  defp file_url(path), do: "file://" <> URI.encode(path)

  defp frame([gap, action, zoom, boxes, edges, diagrams, loading], fit) do
    %{
      gap: gap / 1,
      action: if(action in @actions, do: action, else: nil),
      zoom: :math.log2(zoom / fit),
      boxes: boxes,
      edges: edges,
      diagrams: diagrams,
      loading: loading
    }
  end

  @doc false
  @spec summary(pos_integer(), [frame()], non_neg_integer(), non_neg_integer()) :: run()
  def summary(seed, frames, errors, redraws) do
    slower = fn ms -> Enum.count(frames, &(&1.gap > ms)) end

    %{
      seed: seed,
      frames: length(frames),
      slower: %{20 => slower.(20), 34 => slower.(34), 50 => slower.(50), 100 => slower.(100)},
      redraws: redraws,
      slowest: frames |> Enum.sort_by(& &1.gap, :desc) |> Enum.take(10),
      page_errors: errors
    }
  end

  # One step of the path; the order of the random numbers follows the
  # first version of this fuzzer (a Playwright script), so seeds keep
  # their paths.
  defp step(browser, rnd, ctx) do
    {zoom, browser} = value!(Browser.eval(browser, "SDM_UML.stats().camera.k"))
    deep = :math.log2(zoom / ctx.fit)
    {r, rnd} = next(rnd)
    action = action(r, deep)
    {_, browser} = value!(Browser.eval(browser, "window.__action = #{JSON.encode!(action)}"))
    {sx, sy, sw, sh} = ctx.stage
    {rx, rnd} = next(rnd)
    {ry, rnd} = next(rnd)
    x = sx + 50 + rx * (sw - 100)
    y = sy + 50 + ry * (sh - 100)

    {browser, rnd, ctx} =
      case act(action, browser, rnd, x, y, ctx) do
        {browser, rnd} -> {browser, rnd, ctx}
        changed -> changed
      end

    {rw, rnd} = next(rnd)
    Process.sleep(round(100 + rw * 400))
    {browser, rnd, ctx}
  end

  @doc false
  @spec action(float(), float()) :: String.t()
  def action(r, deep) do
    case Enum.find(@shares, fn {below, _} -> r < below end) do
      {_, :wheel_out} -> if deep > 1, do: "wheel out", else: "wheel in"
      {_, action} -> action
      nil -> "fit"
    end
  end

  defp act(wheel, browser, rnd, x, y, _ctx) when wheel in ["wheel in", "wheel out"] do
    browser = ok!(Browser.mouse(browser, "mouseMoved", x, y))
    {a, rnd} = next(rnd)
    {b, rnd} = next(rnd)
    {c, rnd} = next(rnd)
    n = 5 + floor(a * 30)
    delta = (50 + b * 250) * if(wheel == "wheel in", do: -1, else: 1)
    wait = 8 + floor(c * 40)

    browser =
      Enum.reduce(1..n, browser, fn _, br ->
        br = ok!(Browser.mouse(br, "mouseWheel", x, y, %{"deltaX" => 0, "deltaY" => delta}))
        Process.sleep(wait)
        br
      end)

    {browser, rnd}
  end

  defp act("pinch", browser, rnd, x, y, _ctx) do
    browser = ok!(Browser.mouse(browser, "mouseMoved", x, y))
    {s, rnd} = next(rnd)
    sign = if s < 0.6, do: -1, else: 1

    Enum.reduce(1..40, {browser, rnd}, fn _, {br, rnd} ->
      {d, rnd} = next(rnd)
      # Modifier 2 is Ctrl: a pinch on a touchpad arrives as Ctrl + wheel.
      extra = %{"deltaX" => 0, "deltaY" => sign * (5 + d * 20), "modifiers" => 2}
      br = ok!(Browser.mouse(br, "mouseWheel", x, y, extra))
      Process.sleep(8)
      {br, rnd}
    end)
  end

  defp act("pan", browser, rnd, x, y, _ctx) do
    browser = ok!(Browser.mouse(browser, "mouseMoved", x, y))
    left = %{"button" => "left", "buttons" => 1}

    browser =
      ok!(Browser.mouse(browser, "mousePressed", x, y, Map.put(left, "clickCount", 1)))

    {a, rnd} = next(rnd)
    {b, rnd} = next(rnd)
    dx = (a - 0.5) * 1200
    dy = (b - 0.5) * 800

    browser =
      Enum.reduce(1..25, browser, fn j, br ->
        br = ok!(Browser.mouse(br, "mouseMoved", x + dx * j / 25, y + dy * j / 25, left))
        Process.sleep(12)
        br
      end)

    browser =
      ok!(
        Browser.mouse(
          browser,
          "mouseReleased",
          x + dx,
          y + dy,
          %{"button" => "left", "buttons" => 0, "clickCount" => 1}
        )
      )

    {browser, rnd}
  end

  defp act("jump", browser, rnd, _x, _y, ctx) do
    {a, rnd} = next(rnd)

    if ctx.entries > 0 do
      n = floor(a * ctx.entries)

      script =
        "new Promise(function (done) { var p = SDM_UML.place(#{n}); " <>
          "SDM_UML.flyTo(p[0], p[1], function () { done(true); }); " <>
          "setTimeout(function () { done(true); }, 3000); })"

      {_, browser} = value!(Browser.eval(browser, script, await: true))
      {browser, rnd}
    else
      {browser, rnd}
    end
  end

  # A level is picked inside the page, so that no name leaves it: mostly
  # one of a box that is drawn, sometimes the next one for all boxes of a
  # kind. Without boxes with levels, nothing happens.
  defp act("level", browser, rnd, _x, _y, _ctx) do
    {a, rnd} = next(rnd)
    {b, rnd} = next(rnd)

    script =
      "(function (a, b) { " <>
        "var selects = document.querySelectorAll('#uml-levels select'); " <>
        "if (b < 0.3 && selects.length) { " <>
        "var s = selects[Math.floor(a * selects.length)]; " <>
        "s.selectedIndex = (s.selectedIndex + 1) % s.options.length; " <>
        "s.dispatchEvent(new Event('change')); return true; } " <>
        "var names = document.querySelectorAll('#uml text.levels:not(.shown)'); " <>
        "if (names.length) { var t = names[Math.floor(a * names.length)].__level; " <>
        "if (t) SDM_UML.level(t.box.h, t.n); } " <>
        "return true; })(#{a}, #{b})"

    {_, browser} = value!(Browser.eval(browser, script))
    {browser, rnd}
  end

  # The view is picked by its position in the selector, inside the page, so
  # that its name never leaves it. A view has its own search index and Fit,
  # so both are read again for the steps that follow.
  defp act("view", browser, rnd, _x, _y, ctx) do
    if ctx.views > 1 do
      {a, rnd} = next(rnd)

      script =
        "new Promise(function (done) { " <>
          "var o = document.querySelectorAll('#uml-view-select option')[#{floor(a * ctx.views)}]; " <>
          "SDM_UML.switchView(o.value, function () { done(true); }); " <>
          "setTimeout(function () { done(true); }, 10000); })"

      {_, browser} = value!(Browser.eval(browser, script, await: true))
      {_, browser} = value!(Browser.eval(browser, "SDM_UML.loadSearch(), true"))
      browser = ok!(Browser.wait_for(browser, "SDM_UML.searchIndex() !== null", 120_000))
      {entries, browser} = value!(Browser.eval(browser, "SDM_UML.searchIndex().entries.length"))
      {fit, browser} = value!(Browser.eval(browser, "SDM_UML.stats().camera.k"))
      {browser, rnd, %{ctx | entries: entries, fit: fit}}
    else
      {browser, rnd}
    end
  end

  defp act("fit", browser, rnd, _x, _y, _ctx) do
    {_, browser} =
      value!(Browser.eval(browser, "document.getElementById('uml-fit').click(), true"))

    {browser, rnd}
  end

  # xorshift32, with a seed of 0 taken as 1 (0 would stay 0).
  defp start_seed(seed) do
    case seed &&& 0xFFFFFFFF do
      0 -> 1
      s -> s
    end
  end

  @doc false
  @spec next(non_neg_integer()) :: {float(), non_neg_integer()}
  def next(s) do
    s = bxor(s, s <<< 13 &&& 0xFFFFFFFF)
    s = bxor(s, s >>> 17)
    s = bxor(s, s <<< 5 &&& 0xFFFFFFFF)
    {s / 4_294_967_296, s}
  end

  @doc """
  Formats a report as plain text for the console: one header, then one
  block per seed. Holds only numbers and step names (see the module
  documentation).
  """
  @spec format(report()) :: String.t()
  def format(report) do
    map =
      if report.entries,
        do: "map: #{report.entries} search entries, #{report.views} views\n",
        else: ""

    header =
      "sdm diagnose map: #{report.browser}#{if report.sandbox, do: "", else: " (without sandbox)"}, CPU slowdown #{report.slowdown}, " <>
        "#{report.steps} steps per seed\n" <>
        map <>
        "frame times depend on the machine: compare runs on the same machine, not absolute values\n"

    IO.iodata_to_binary([header | Enum.map(report.runs, &format_run/1)])
  end

  defp format_run(%{error: reason} = run), do: "\nseed #{run.seed}: failed (#{reason(reason)})\n"

  defp format_run(run) do
    slowest = run.slowest |> Enum.map(& &1.gap) |> Enum.max(fn -> 0.0 end)

    head =
      "\nseed #{run.seed}: #{run.frames} frames, #{run.redraws} redraws, " <>
        "slower than 20 ms: #{run.slower[20]}, 34 ms: #{run.slower[34]}, " <>
        "50 ms: #{run.slower[50]}, 100 ms: #{run.slower[100]}, slowest #{round(slowest)} ms, " <>
        "page errors: #{run.page_errors}\n"

    lines =
      for f <- run.slowest do
        "  #{pad(round(f.gap), 6)} ms  #{String.pad_trailing(f.action || "start", 9)}  " <>
          "zoom #{pad(:erlang.float_to_binary(f.zoom / 1, decimals: 1), 5)} doublings over Fit, " <>
          "boxes #{f.boxes}, edges #{f.edges}, diagrams #{f.diagrams}, loading #{f.loading}\n"
      end

    [head | lines]
  end

  defp pad(value, width), do: value |> to_string() |> String.pad_leading(width)

  @doc "A short English description of an error reason, without any content of the map."
  @spec reason(term()) :: String.t()
  def reason(:map_not_built), do: "the web map has not been built yet (no index.html)"

  def reason(:no_browser),
    do: "no Chromium, Chrome or Edge found; give one with --browser or SDM_BROWSER"

  def reason(:unsupported_platform), do: "needs a POSIX shell (Linux or macOS)"
  def reason(:browser_exited), do: "the browser exited"
  def reason(:timeout), do: "the browser did not answer in time"
  def reason({:protocol, method}), do: "the browser refused #{method}"
  def reason({:script, _}), do: "a script in the page failed"
  def reason(_), do: "unknown error"
end
