# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Fuzz.Browser do
  @moduledoc """
  A headless Chromium-based browser (Chromium, Chrome or Edge), driven over
  the Chrome DevTools Protocol for `SdmapWebmap.Fuzz`.

  The protocol runs over a pipe (`--remote-debugging-pipe`): the browser
  reads commands from file descriptor 3 and writes replies to 4, each a JSON
  message ended by a NUL byte. No network port is opened. An Erlang port
  only connects standard input and output, so the browser is started through
  `/bin/sh`, which moves them to 3 and 4. That needs a POSIX shell: Linux
  and macOS, not Windows.

  The browser gets a fresh profile in a temporary folder, which `stop/1`
  removes, and flags that turn off its own background traffic (updates,
  sync, first-run pages). Each page is set offline by `open_page/1`.

  Errors are structured and never carry protocol or page messages, because
  those can quote the map's content.
  """

  import Bitwise

  defstruct [:port, :profile, buffer: "", next_id: 1, session: nil, sandbox: true]

  @typedoc "A running browser."
  @type t :: %__MODULE__{
          port: port(),
          profile: Path.t(),
          buffer: binary(),
          next_id: pos_integer(),
          session: String.t() | nil,
          sandbox: boolean()
        }

  @typedoc "Why the browser could not do what was asked."
  @type reason ::
          :no_browser
          | :unsupported_platform
          | :browser_exited
          | :timeout
          | {:protocol, String.t()}
          | {:script, String.t()}

  @names ~w(chromium chromium-browser google-chrome google-chrome-stable chrome microsoft-edge msedge)
  @mac_paths [
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
  ]

  @call_timeout 60_000
  # An input event is acknowledged within a frame or two; one that is not
  # within this time is reported as a timeout of the run, not a hang.
  @input_timeout 15_000

  @doc """
  Finds the browser to start: `explicit` (the `--browser` option) if given,
  else the `SDMAP_BROWSER` environment variable, else the first of
  #{Enum.map_join(@names, ", ", &"`#{&1}`")} on the `PATH`, else the usual
  places on macOS.
  """
  @spec find(String.t() | nil) :: {:ok, Path.t()} | {:error, :no_browser}
  def find(explicit \\ nil) do
    case explicit || System.get_env("SDMAP_BROWSER") do
      path when is_binary(path) and path != "" ->
        if executable?(path), do: {:ok, path}, else: {:error, :no_browser}

      _ ->
        found =
          Enum.find_value(@names, &System.find_executable/1) ||
            Enum.find(@mac_paths, &executable?/1)

        if found, do: {:ok, found}, else: {:error, :no_browser}
    end
  end

  defp executable?(path) do
    case File.stat(path) do
      {:ok, %File.Stat{type: :regular, mode: mode}} -> (mode &&& 0o111) != 0
      _ -> false
    end
  end

  @doc "The command line flags the browser is started with."
  @spec flags(Path.t(), boolean()) :: [String.t()]
  def flags(profile, no_sandbox?) do
    [
      "--headless",
      "--remote-debugging-pipe",
      "--user-data-dir=" <> profile,
      "--no-first-run",
      "--no-default-browser-check",
      "--disable-extensions",
      "--disable-sync",
      "--disable-background-networking",
      # Without these, Chromium may throttle a page it considers hidden and
      # delay input that arrives quickly, so input commands wait.
      "--disable-background-timer-throttling",
      "--disable-backgrounding-occluded-windows",
      "--disable-renderer-backgrounding",
      "--disable-ipc-flooding-protection",
      "--disable-component-update",
      "--disable-default-apps",
      "--metrics-recording-only",
      "--mute-audio",
      # The map is opened from file:// and loads its diagrams as scripts
      # from next to it, which works without further flags.
      "--window-size=1600,1000"
    ] ++ if(no_sandbox?, do: ["--no-sandbox"], else: []) ++ ["about:blank"]
  end

  @doc """
  Starts the browser at `executable` with a fresh profile.

  The browser keeps its sandbox where it can. As root or inside a
  container, Chromium cannot start with it (it needs user namespaces, which
  containers usually block), so it runs without it there, inside the
  container's own isolation. Hosts that restrict user namespaces in other
  ways (such as AppArmor on Ubuntu 24.04) make the browser exit at once; it
  is then started a second time, without the sandbox, and `sandbox?/1`
  says so. `sandbox: false` starts it without the sandbox right away.
  """
  @spec start(Path.t(), keyword()) :: {:ok, t()} | {:error, reason()}
  def start(executable, opts \\ []) do
    sandbox = Keyword.get(opts, :sandbox, not (root?() or container?()))

    with {:ok, sh} <- shell() do
      case launch(sh, executable, sandbox) do
        {:error, :browser_exited} when sandbox -> launch(sh, executable, false)
        result -> result
      end
    end
  end

  defp launch(sh, executable, sandbox) do
    profile =
      Path.join(
        System.tmp_dir!(),
        "sdmap-diagnose-#{System.pid()}-#{System.unique_integer([:positive])}"
      )

    File.mkdir_p!(profile)
    script = ~s(exec "$0" "$@" 3<&0 4>&1 1>/dev/null 2>&1)

    port =
      Port.open({:spawn_executable, sh}, [
        :binary,
        :exit_status,
        :use_stdio,
        args: ["-c", script, executable | flags(profile, not sandbox)]
      ])

    browser = %__MODULE__{port: port, profile: profile, sandbox: sandbox}

    case call(browser, "Browser.getVersion", %{}) do
      {:ok, _, browser} ->
        {:ok, browser}

      {:error, reason, browser} ->
        stop(browser)
        {:error, reason}
    end
  end

  @doc "Whether the browser runs with its sandbox."
  @spec sandbox?(t()) :: boolean()
  def sandbox?(browser), do: browser.sandbox

  defp shell do
    case {:os.type(), System.find_executable("sh")} do
      {{:unix, _}, sh} when is_binary(sh) -> {:ok, sh}
      _ -> {:error, :unsupported_platform}
    end
  end

  defp container?, do: File.exists?("/.dockerenv") or File.exists?("/run/.containerenv")

  defp root? do
    case File.read("/proc/self/status") do
      {:ok, status} -> Regex.match?(~r/^Uid:\s+0\s/m, status)
      _ -> System.get_env("USER") == "root"
    end
  end

  @doc "The browser's product and version, such as `HeadlessChrome/131.0.6778.85`."
  @spec version(t()) :: {:ok, String.t(), t()} | {:error, reason(), t()}
  def version(browser) do
    case call(browser, "Browser.getVersion", %{}) do
      {:ok, %{"product" => product}, browser} when is_binary(product) -> {:ok, product, browser}
      {:ok, _, browser} -> {:error, {:protocol, "Browser.getVersion"}, browser}
      error -> error
    end
  end

  @doc """
  Opens a new page, 1600 × 1000 pixels and offline, and makes it the target
  of `page_call/4` and the helpers built on it.
  """
  @spec open_page(t()) :: {:ok, t()} | {:error, reason(), t()}
  def open_page(browser) do
    with {:ok, %{"targetId" => target}, browser} <-
           call(browser, "Target.createTarget", %{"url" => "about:blank"}),
         {:ok, %{"sessionId" => session}, browser} <-
           call(browser, "Target.attachToTarget", %{"targetId" => target, "flatten" => true}),
         browser = %{browser | session: session},
         {:ok, _, browser} <- page_call(browser, "Page.enable", %{}),
         {:ok, _, browser} <- page_call(browser, "Network.enable", %{}),
         {:ok, _, browser} <-
           page_call(browser, "Network.emulateNetworkConditions", %{
             "offline" => true,
             "latency" => 0,
             "downloadThroughput" => -1,
             "uploadThroughput" => -1
           }),
         {:ok, _, browser} <-
           page_call(browser, "Emulation.setDeviceMetricsOverride", %{
             "width" => 1600,
             "height" => 1000,
             "deviceScaleFactor" => 1,
             "mobile" => false
           }) do
      {:ok, browser}
    end
  end

  @doc "Closes the current page."
  @spec close_page(t()) :: t()
  def close_page(%__MODULE__{session: nil} = browser), do: browser

  def close_page(browser) do
    case page_call(browser, "Target.getTargetInfo", %{}) do
      {:ok, %{"targetInfo" => %{"targetId" => target}}, browser} ->
        case call(%{browser | session: nil}, "Target.closeTarget", %{"targetId" => target}) do
          {_, _, browser} -> browser
        end

      {_, _, browser} ->
        %{browser | session: nil}
    end
  end

  @doc """
  Evaluates `expression` in the current page and returns its value. With
  `await: true`, a promise is awaited first.
  """
  @spec eval(t(), String.t(), keyword()) :: {:ok, term(), t()} | {:error, reason(), t()}
  def eval(browser, expression, opts \\ []) do
    params = %{
      "expression" => expression,
      "returnByValue" => true,
      "awaitPromise" => Keyword.get(opts, :await, false)
    }

    case page_call(
           browser,
           "Runtime.evaluate",
           params,
           Keyword.get(opts, :timeout, @call_timeout)
         ) do
      {:ok, %{"exceptionDetails" => _}, browser} ->
        {:error, {:script, "Runtime.evaluate"}, browser}

      {:ok, %{"result" => result}, browser} ->
        {:ok, Map.get(result, "value"), browser}

      {:ok, _, browser} ->
        {:error, {:protocol, "Runtime.evaluate"}, browser}

      error ->
        error
    end
  end

  @doc """
  Evaluates `expression` until it is true, every 50 ms, for at most
  `timeout` milliseconds.
  """
  @spec wait_for(t(), String.t(), non_neg_integer()) :: {:ok, t()} | {:error, reason(), t()}
  def wait_for(browser, expression, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    poll(browser, expression, deadline)
  end

  defp poll(browser, expression, deadline) do
    case eval(browser, "!!(" <> expression <> ")") do
      {:ok, true, browser} ->
        {:ok, browser}

      {:ok, _, browser} ->
        if System.monotonic_time(:millisecond) >= deadline do
          {:error, :timeout, browser}
        else
          Process.sleep(50)
          poll(browser, expression, deadline)
        end

      error ->
        error
    end
  end

  @doc """
  Sends a mouse event to the current page (`Input.dispatchMouseEvent`), such
  as `"mouseMoved"`, `"mouseWheel"`, `"mousePressed"` or `"mouseReleased"`.
  `extra` adds parameters such as `deltaY`, `button` or `modifiers`.
  """
  @spec mouse(t(), String.t(), number(), number(), map()) :: {:ok, t()} | {:error, reason(), t()}
  def mouse(browser, type, x, y, extra \\ %{}) do
    params = Map.merge(%{"type" => type, "x" => x, "y" => y}, extra)

    case page_call(browser, "Input.dispatchMouseEvent", params, @input_timeout) do
      {:ok, _, browser} -> {:ok, browser}
      error -> error
    end
  end

  @doc "Sends a protocol command to the current page."
  @spec page_call(t(), String.t(), map(), timeout()) ::
          {:ok, map(), t()} | {:error, reason(), t()}
  def page_call(browser, method, params, timeout \\ @call_timeout)

  def page_call(%__MODULE__{session: nil} = browser, method, _params, _timeout),
    do: {:error, {:protocol, method}, browser}

  def page_call(browser, method, params, timeout), do: call(browser, method, params, timeout)

  @doc """
  Sends a protocol command (to the browser, or to the current page if one
  is open) and waits for its reply. Events in between are skipped.
  """
  @spec call(t(), String.t(), map(), timeout()) :: {:ok, map(), t()} | {:error, reason(), t()}
  def call(browser, method, params, timeout \\ @call_timeout) do
    id = browser.next_id
    message = %{"id" => id, "method" => method, "params" => params}

    message =
      if browser.session, do: Map.put(message, "sessionId", browser.session), else: message

    browser = %{browser | next_id: id + 1}

    try do
      Port.command(browser.port, [JSON.encode!(message), 0])
      deadline = System.monotonic_time(:millisecond) + timeout
      await(browser, id, method, deadline)
    rescue
      ArgumentError -> {:error, :browser_exited, browser}
    end
  end

  defp await(browser, id, method, deadline) do
    case :binary.split(browser.buffer, <<0>>) do
      [message, rest] ->
        browser = %{browser | buffer: rest}

        case JSON.decode(message) do
          {:ok, %{"id" => ^id, "result" => result}} -> {:ok, result, browser}
          {:ok, %{"id" => ^id}} -> {:error, {:protocol, method}, browser}
          _ -> await(browser, id, method, deadline)
        end

      [_incomplete] ->
        port = browser.port
        wait = max(deadline - System.monotonic_time(:millisecond), 0)

        receive do
          {^port, {:data, data}} ->
            await(%{browser | buffer: browser.buffer <> data}, id, method, deadline)

          {^port, {:exit_status, _}} ->
            {:error, :browser_exited, browser}
        after
          wait -> {:error, :timeout, browser}
        end
    end
  end

  @doc """
  Closes the browser and removes its profile. Waits up to five seconds for
  it to exit.
  """
  @spec stop(t()) :: :ok
  def stop(browser) do
    port = browser.port

    case call(%{browser | session: nil}, "Browser.close", %{}, 5_000) do
      {:error, :browser_exited, _} ->
        :ok

      _ ->
        receive do
          {^port, {:exit_status, _}} -> :ok
        after
          5_000 -> :ok
        end
    end

    try do
      Port.close(port)
    rescue
      ArgumentError -> :ok
    end

    File.rm_rf(browser.profile)
    :ok
  end
end
