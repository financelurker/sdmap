# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Steps do
  @moduledoc """
  The output of `acquire`, `build` and `run`, step by step as `cargo` does
  it, all on standard error; standard output stays empty.

  Each finished step prints a line with its status word in front, such as
  `Acquired 1 source in 0.4 s`. Each diagnostic prints as a block as soon
  as it is known: an analyzer's when the analyzer is done. In a terminal,
  and without `--verbose`, a progress display under these lines shows the
  running step with a bar, and the running analyzer's own bar when it
  reports one; it overwrites itself and is gone at the end.

  Without `--details`, Java class names in messages lose their package and
  only errors show where they come from; with it, sources and analyzers
  get a line each.
  """

  use GenServer

  defmodule Bar do
    @moduledoc """
    A line of the progress display of `SdmapCli.Steps`. Every line of the
    display is one of these, drawn by one function, so that each shows a
    bar: how many of `total` `unit` are `done`, what is being worked on
    (`detail`) and since when (`since`, monotonic milliseconds). A bar of
    `depth` 1 or 2 shows the work inside the bar above it, such as the
    running analyzer and its current source.
    """

    @enforce_keys [:label, :done, :total, :unit]
    defstruct [:label, :done, :total, :unit, detail: nil, since: nil, depth: 0]

    @type t :: %__MODULE__{
            label: String.t(),
            done: non_neg_integer(),
            total: non_neg_integer(),
            unit: String.t(),
            detail: String.t() | nil,
            since: integer() | nil,
            depth: 0..2
          }
  end

  alias SdmapCore.{Config, Snapshot}
  alias SdmapSdk.Diagnostic

  @word 12
  # The column the bars start after: room for two levels of labels.
  @label 16
  @bar 30
  # Progress is drawn at most once per interval, and only when it changed.
  @interval 100

  @typedoc "The settings: whether to draw progress, use color and show details; the width."
  @type settings :: %{
          progress: boolean(),
          color: boolean(),
          details: boolean(),
          width: pos_integer()
        }

  @doc "Starts the output of one command on the configuration at `config_path`."
  @spec start(settings(), Path.t()) :: pid()
  def start(settings, config_path) do
    {:ok, pid} = GenServer.start_link(__MODULE__, {settings, config_path})
    pid
  end

  @doc "Says that the build starts: until it reports a step, it checks the map cache."
  @spec building(pid()) :: :ok
  def building(pid), do: GenServer.call(pid, :building, :infinity)

  @doc "The function to pass as option `progress` to `SdmapCore.acquire/3` and `SdmapCore.build/3`."
  @spec progress(pid()) :: (term() -> :ok)
  def progress(pid), do: fn event -> GenServer.call(pid, {:event, event}, :infinity) end

  @doc """
  Prints the outcome of acquire: its diagnostics and the `Acquired` line.
  Returns the exit code: 2 if acquire failed, 1 with errors, else 0.
  """
  @spec acquired(pid(), {:ok, SdmapCore.Acquire.report()} | {:error, [Diagnostic.t()]}, Path.t()) ::
          0..2
  def acquired(pid, result, config_path),
    do: GenServer.call(pid, {:acquired, result, config_path}, :infinity)

  @doc """
  Prints the outcome of a build: the diagnostics not yet printed and the
  lines of the outputs. Returns the exit code as `acquired/3` does.
  """
  @spec built(pid(), {:ok, SdmapCore.Build.report()} | {:error, [Diagnostic.t()]}) :: 0..2
  def built(pid, result), do: GenServer.call(pid, {:built, result}, :infinity)

  @doc "Prints the last line, `Finished` or `Failed`, ends the output and returns `code`."
  @spec finish(pid(), 0..2) :: 0..2
  def finish(pid, code) do
    :ok = GenServer.call(pid, {:finish, code}, :infinity)
    GenServer.stop(pid)
    code
  end

  ## Server

  @impl true
  def init({settings, config_path}) do
    if settings.progress do
      # The cursor would blink over the bars; finish/2 shows it again, and
      # bin/sdmap does so too if the command ends otherwise.
      IO.write(:stderr, "\e[?25l")
      Process.send_after(self(), :tick, @interval)
    end

    {name, sources} =
      case Config.load(config_path) do
        {:ok, config} -> {config.name, Enum.map(config.sources, & &1.source)}
        {:error, _} -> {nil, []}
      end

    {:ok,
     Map.merge(settings, %{
       started: now(),
       step: nil,
       drawn: 0,
       shown: [],
       drawn_at: nil,
       interval: Map.get(settings, :interval, @interval),
       last: nil,
       printed: [],
       errors: 0,
       warnings: 0,
       sources: %{},
       old: [],
       built?: false,
       keyed: false,
       candidates: 0,
       analyzers: 0,
       analyzing: nil,
       checking: nil,
       outputs: {0, 0},
       outputs_started: {nil, 0, now()},
       output_bar: nil,
       build_started: nil,
       map_started: nil,
       name: name,
       config_sources: sources
     })}
  end

  @impl true
  def handle_info(:tick, st) do
    Process.send_after(self(), :tick, @interval)
    {:noreply, draw(st)}
  end

  @impl true
  def handle_call(:building, _from, st),
    do: {:reply, :ok, %{st | build_started: now()} |> step(:checking) |> draw()}

  def handle_call({:event, event}, _from, st), do: {:reply, :ok, st |> event(event) |> draw()}

  def handle_call({:acquired, {:error, diagnostics}, _path}, _from, st),
    do: {:reply, 2, st |> diagnostics(diagnostics) |> step(nil)}

  def handle_call({:acquired, {:ok, report}, path}, _from, st) do
    st = diagnostics(st, report.diagnostics)
    {line, color, old} = acquired_line(report.sources, path, st)
    st = st |> status("Acquired", line, color) |> Map.put(:old, old) |> step(nil)
    {:reply, code(report.diagnostics), st}
  end

  def handle_call({:built, {:error, diagnostics}}, _from, st),
    do: {:reply, 2, st |> diagnostics(diagnostics) |> step(nil)}

  def handle_call({:built, {:ok, report}}, _from, st) do
    st = st |> diagnostics(report.diagnostics -- st.printed) |> step(nil)
    written = report.outputs -- report.kept
    {_, _, t} = st.outputs_started
    st = if written == [], do: st, else: status(st, "Wrote", "#{dirs(written)} in #{since(t)}")

    st =
      if report.kept == [], do: st, else: status(st, "Kept", "#{dirs(report.kept)} (unchanged)")

    {:reply, code(report.diagnostics), st}
  end

  def handle_call({:finish, code}, _from, st) do
    st = step(st, nil)
    counts = counts(st)

    {word, text, color} =
      cond do
        code == 2 ->
          no_map = if st.build_started != nil and not st.built?, do: ", no map built", else: ""
          {"Failed", "in #{since(st.started)}#{counts}#{no_map}", :red}

        st.old != [] and st.built? ->
          old = Enum.join(st.old, ", ")

          {"Finished", "in #{since(st.started)}#{counts}; the map uses an old snapshot of #{old}",
           :yellow}

        st.errors > 0 ->
          {"Finished", "in #{since(st.started)}#{counts}", :yellow}

        true ->
          {"Finished", "in #{since(st.started)}#{counts}", :green}
      end

    st = st |> blank() |> status(word, text, color)
    if st.progress, do: IO.write(:stderr, "\e[?25h")
    {:reply, :ok, st}
  end

  ## Events

  defp event(st, {:sources, n}),
    do: %{st | sources: %{total: n, done: 0, current: nil, since: now()}} |> step(:acquiring)

  defp event(st, {:source, id, :started}), do: put_in(st.sources.current, id)

  defp event(st, {:source, id, status}) do
    st = update_in(st.sources.done, &(&1 + 1))

    if st.details and status != :failed,
      do: status(st, to_string(status) |> String.capitalize(), source_text(id, st)),
      else: st
  end

  defp event(st, {:cache, :hit}),
    do: status(st, "Reused", "cached map in #{since(st.build_started)} (snapshot unchanged)")

  defp event(st, {:cache, :miss}), do: st

  defp event(st, {:cache, :keyed}), do: %{st | keyed: true}

  defp event(st, {:analyzers, n}), do: %{st | candidates: n}

  defp event(st, {:analyzer, type, :started}) do
    since = if st.analyzing, do: st.analyzing.since, else: now()

    %{st | analyzing: %{since: since, current: type, started: now(), bar: nil, nested: nil}}
    |> step(:analyzing)
  end

  defp event(st, {:analyzer, _type, {:progress, done, total, unit}}),
    do: put_in(st.analyzing.bar, {done, total, unit})

  defp event(st, {:analyzer, _type, {:progress, name, done, total, unit}}),
    do: put_in(st.analyzing.nested, {name, done, total, unit})

  defp event(st, {:analyzer, type, {_done_or_failed, diagnostics}}) do
    st = %{st | analyzers: st.analyzers + 1}
    st = diagnostics(st, diagnostics)

    if st.details,
      do: status(st, "Analyzed", "#{type} in #{since(st.analyzing.started)}"),
      else: st
  end

  defp event(st, {:map, :started}) do
    st =
      if st.analyzing,
        do:
          status(
            st,
            "Analyzed",
            "#{plural(st.analyzers, "analyzer")} in #{since(st.analyzing.since)}"
          ),
        else: st

    %{st | map_started: now()} |> step(:building)
  end

  defp event(st, {:map, {:checking, done, total}}), do: %{st | checking: {done, total}}

  defp event(st, {:map, {:built, elements, links, diagnostics}}) do
    st = diagnostics(st, diagnostics -- st.printed)
    text = "#{map_name(st)}, #{elements} elements, #{links} links in #{since(st.map_started)}"
    %{st | built?: true} |> status("Built", text) |> step(nil)
  end

  defp event(st, {:outputs, n}),
    do: %{st | outputs: {0, n}, outputs_started: {nil, n, now()}} |> step(:writing)

  defp event(st, {:output, dir, :started}) do
    {_, n, t} = st.outputs_started
    %{st | outputs_started: {Path.relative_to_cwd(dir), n, t}, output_bar: nil}
  end

  defp event(st, {:output, _dir, {:progress, done, total, unit}}),
    do: %{st | output_bar: {done, total, unit}}

  defp event(st, {:output, _dir, _status}) do
    {done, n} = st.outputs
    %{st | outputs: {done + 1, n}}
  end

  defp event(st, _unknown), do: st

  ## Lines

  defp acquired_line(sources, path, st) do
    total = map_size(sources)
    acquired = Enum.count(sources, fn {_, s} -> s == :acquired end)
    frozen = for {id, :kept} <- sources, do: id
    failed = for {id, :failed} <- sources, do: id
    in_snapshot = snapshot_ids(path)
    {old, missing} = Enum.split_with(Enum.sort(failed), &(&1 in in_snapshot))
    t = if st.sources == %{}, do: since(st.started), else: since(st.sources.since)

    count =
      if acquired == total,
        do: plural(total, "source"),
        else: "#{acquired} of #{plural(total, "source")}"

    notes =
      [
        if(frozen != [], do: "kept frozen #{Enum.join(Enum.sort(frozen), ", ")}"),
        if(old != [], do: "#{Enum.join(old, ", ")} kept from the last snapshot"),
        if(missing != [], do: "#{Enum.join(missing, ", ")} missing")
      ]
      |> Enum.reject(&is_nil/1)

    text = Enum.join(["#{count} in #{t}" | notes], "; ")
    {text, if(failed == [], do: :green, else: :yellow), old}
  end

  defp snapshot_ids(path) do
    with {:ok, config} <- Config.load(path),
         {:ok, manifest} <- Snapshot.read_manifest(config.snapshot_dir) do
      for s <- manifest["sources"], do: s["id"]
    else
      _ -> []
    end
  end

  defp source_text(id, st) do
    case Enum.find(st.config_sources, &(&1.id == id)) do
      nil ->
        id

      s ->
        path = s.options["path"]
        parts = [s.type, to_string(s.mode)] ++ if(is_binary(path), do: [path], else: [])
        "#{id} (#{Enum.join(parts, ", ")})"
    end
  end

  defp counts(st) do
    [{st.errors, "error"}, {st.warnings, "warning"}]
    |> Enum.reject(fn {n, _} -> n == 0 end)
    |> Enum.map_join(fn {n, word} -> ", " <> plural(n, word) end)
  end

  defp code(diagnostics),
    do: if(Enum.any?(diagnostics, &(&1.severity == :error)), do: 1, else: 0)

  defp dirs(dirs), do: Enum.map_join(dirs, ", ", &Path.relative_to_cwd/1)

  defp map_name(%{name: nil}), do: "map"
  defp map_name(%{name: name}), do: "map #{name}"

  defp plural(1, word), do: "1 #{word}"
  defp plural(n, word), do: "#{n} #{word}s"

  ## Diagnostics

  defp diagnostics(st, []), do: st

  defp diagnostics(st, list) do
    apart = if st.last == :status, do: "\n", else: ""
    st = output(st, apart <> Enum.map_join(list, &block(&1, st)))

    %{
      st
      | last: :diagnostic,
        printed: st.printed ++ list,
        errors: st.errors + Enum.count(list, &(&1.severity == :error)),
        warnings: st.warnings + Enum.count(list, &(&1.severity == :warning))
    }
  end

  @doc """
  A diagnostic as a block: `warning[code] message`, and below it, indented,
  where it comes from (always for an error, else only with `details`).
  Without `details`, Java class names in the message lose their package.
  """
  @spec block(Diagnostic.t(), %{
          required(:details) => boolean(),
          required(:color) => boolean(),
          optional(atom()) => term()
        }) :: String.t()
  def block(%Diagnostic{} = d, %{details: details, color: color}) do
    head =
      paint("#{d.severity}[#{d.code}]", if(d.severity == :error, do: :red, else: :yellow), color)

    message = if details, do: d.message, else: short_classes(d.message)

    where =
      if (details or d.severity == :error) and d.location != %{},
        do: "  " <> location(d.location) <> "\n",
        else: ""

    "#{head} #{message}\n#{where}"
  end

  defp location(location) do
    location
    |> Enum.sort()
    |> Enum.map_join(", ", fn {k, v} -> "#{k} #{inspect(value(v))}" end)
  end

  defp value(v) when is_binary(v) do
    cond do
      v =~ ~r/\A[0-9a-f]{64}\z/ -> String.slice(v, 0, 8)
      Path.type(v) == :absolute -> Path.relative_to_cwd(v)
      true -> v
    end
  end

  defp value(v), do: to_string(v)

  # org.example.owner.OwnerController -> OwnerController
  defp short_classes(text),
    do: Regex.replace(~r/\b(?:[a-z_][a-z0-9_]*\.)+([A-Z][\w$]*)/, text, "\\1")

  ## Drawing

  defp status(st, word, text, color \\ :green) do
    apart = if st.last == :diagnostic, do: "\n", else: ""
    line = paint(String.pad_leading(word, @word), color, st.color) <> " " <> text <> "\n"
    %{output(st, apart <> line) | last: :status}
  end

  defp blank(st) do
    text = if st.last != nil, do: "\n", else: ""
    %{output(st, text) | last: :blank}
  end

  # The progress display goes when the next line is written or it is drawn
  # again, not before: an empty display in between would flicker.
  defp step(st, step), do: %{st | step: step}

  # Writes `text` where the progress display is, in one piece with what
  # erases the display, so that a terminal never shows it half drawn. The
  # display is drawn again at once after it.
  defp output(st, text) do
    IO.write(:stderr, erase(st) <> text)
    %{st | drawn: 0, shown: [], drawn_at: nil}
  end

  defp erase(%{drawn: 0}), do: ""
  defp erase(st), do: home(st) <> "\e[J"

  # Back to the first column of the first line of the display.
  defp home(%{drawn: 1}), do: "\r"
  defp home(%{drawn: n}), do: "\r\e[#{n - 1}A"

  defp draw(%{progress: false} = st), do: st

  defp draw(st) do
    lines = st |> display() |> Enum.map(&fit(&1, st.width))
    now = now()

    cond do
      lines == st.shown ->
        st

      st.drawn_at != nil and now - st.drawn_at < st.interval ->
        st

      lines == [] ->
        output(st, "")

      true ->
        # Each line overwrites the one before it and erases what is left of
        # it; what is below the display goes.
        text = Enum.map_join(lines, "\n", &(&1 <> "\e[K")) <> "\e[J"
        IO.write(:stderr, if(st.drawn == 0, do: "", else: home(st)) <> text)
        %{st | drawn: length(lines), shown: lines, drawn_at: now}
    end
  end

  # Diagnostics stand apart from what follows them.
  defp display(st) do
    case lines(st) do
      [] -> []
      lines when st.last == :diagnostic -> ["" | lines]
      lines -> lines
    end
  end

  # The lines of the display: bars, and nothing else; one without a total
  # yet is left out.
  defp lines(st) do
    case st |> bars() |> Enum.filter(&(&1.total > 0)) do
      [] -> []
      [top | _] = bars -> Enum.map(bars, &render(&1, top.label, st))
    end
  end

  @spec bars(map()) :: [Bar.t()]
  defp bars(%{step: :acquiring, sources: s}),
    do: [
      %Bar{
        label: "Acquiring",
        done: s.done,
        total: s.total,
        unit: "sources",
        detail: s.current,
        since: s.since
      }
    ]

  defp bars(%{step: :checking} = st),
    do: [
      %Bar{
        label: "Checking",
        done: if(st.keyed, do: 1, else: 0),
        total: 2,
        unit: "steps",
        detail: "map cache",
        since: st.build_started
      }
    ]

  defp bars(%{step: :analyzing, analyzing: a} = st) do
    inner =
      for {done, total, unit} <- [a.bar],
          do: %Bar{label: a.current, done: done, total: total, unit: unit, depth: 1}

    nested =
      for {name, done, total, unit} <- [a.nested],
          do: %Bar{label: name, done: done, total: total, unit: unit, depth: 2}

    [
      %Bar{
        label: "Analyzing",
        done: st.analyzers,
        total: max(st.candidates, st.analyzers + 1),
        unit: "analyzers",
        detail: if(inner == [], do: a.current),
        since: a.since
      }
      | inner ++ if(inner == [], do: [], else: nested)
    ]
  end

  # Until the map check reports, the map document is built: a moment.
  defp bars(%{step: :building, checking: nil}), do: []

  defp bars(%{step: :building, checking: {done, total}} = st),
    do: [
      %Bar{
        label: "Building",
        done: done,
        total: total,
        unit: "elements and links",
        since: st.map_started
      }
    ]

  defp bars(%{step: :writing, outputs: {done, n}, outputs_started: {dir, _, t}} = st) do
    inner =
      for {d, total, unit} <- [st.output_bar],
          dir != nil,
          do: %Bar{label: dir, done: d, total: total, unit: unit, depth: 1}

    [
      %Bar{
        label: "Writing",
        done: done,
        total: n,
        unit: "outputs",
        detail: if(inner == [], do: dir),
        since: t
      }
      | inner
    ]
  end

  defp bars(_st), do: []

  # The one way a line of the display is drawn. All bars start in the same
  # column; the label of a bar inside another starts under the first
  # letter of the step's word, one more for each level, after a "└ ".
  defp render(%Bar{} = b, word, st) do
    [
      paint(label(b, word), :cyan, st.color) <> " " <> bar(b.done, b.total, st),
      "#{b.done}/#{b.total} #{b.unit}",
      b.detail,
      b.since && since(b.since)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("  ")
  end

  defp label(%Bar{depth: 0, label: label}, _word),
    do: String.pad_trailing(String.pad_leading(label, @word), @label)

  defp label(%Bar{depth: depth, label: label}, word) do
    indent = String.duplicate(" ", @word - String.length(word) + 1 + 2 * (depth - 1))
    text = indent <> "└ " <> label

    if String.length(text) > @label,
      do: String.slice(text, 0, @label - 1) <> "…",
      else: String.pad_trailing(text, @label)
  end

  defp bar(_done, 0, _st), do: ""

  defp bar(done, total, st) do
    full = div(@bar * min(done, total), total)

    paint(String.duplicate("█", full), :cyan, st.color) <>
      dim(String.duplicate("░", @bar - full), st)
  end

  # Cuts a line to the width, counting only what is not an escape sequence.
  defp fit(line, width) do
    {out, _} =
      Regex.split(~r/\e\[[0-9;]*m/, line, include_captures: true)
      |> Enum.reduce({"", width - 1}, fn
        "\e[" <> _ = esc, {acc, left} ->
          {acc <> esc, left}

        text, {acc, left} ->
          {acc <> String.slice(text, 0, max(left, 0)), left - String.length(text)}
      end)

    out
  end

  defp dim(text, st), do: paint(text, :dim, st.color)

  defp paint(text, _color, false), do: text
  defp paint(text, :green, true), do: "\e[1;32m#{text}\e[0m"
  defp paint(text, :yellow, true), do: "\e[1;33m#{text}\e[0m"
  defp paint(text, :red, true), do: "\e[1;31m#{text}\e[0m"
  defp paint(text, :cyan, true), do: "\e[1;36m#{text}\e[0m"
  defp paint(text, :dim, true), do: "\e[2m#{text}\e[0m"

  defp now, do: System.monotonic_time(:millisecond)

  defp since(t), do: duration(now() - t)

  @doc """
  Formats a duration in milliseconds: tenths of a second below a minute,
  whole hours, minutes and seconds from a minute on, leaving out the units
  that are 0.

      iex> SdmapCli.Steps.duration(2_345)
      "2.3 s"

      iex> SdmapCli.Steps.duration(65_400)
      "1 min 5 s"

      iex> SdmapCli.Steps.duration(3_725_000)
      "1 h 2 min 5 s"
  """
  @spec duration(non_neg_integer()) :: String.t()
  def duration(ms) when ms < 60_000, do: :erlang.float_to_binary(ms / 1000, decimals: 1) <> " s"

  def duration(ms) do
    s = div(ms, 1000)

    [{div(s, 3600), "h"}, {div(rem(s, 3600), 60), "min"}, {rem(s, 60), "s"}]
    |> Enum.reject(fn {n, _} -> n == 0 end)
    |> Enum.map_join(" ", fn {n, unit} -> "#{n} #{unit}" end)
  end
end
