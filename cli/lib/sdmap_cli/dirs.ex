# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Dirs do
  @moduledoc """
  The folders where SDMap keeps the settings of a user and what it writes
  for each project, after the XDG Base Directory Specification.

  A variable counts only when it holds an absolute path; unset, empty or
  relative, its default applies.

  | Folder | Variable | Linux default | macOS default |
  |---|---|---|---|
  | `config` | `XDG_CONFIG_HOME` | `~/.config/sdmap` | `~/.config/sdmap` |
  | `cache` | `XDG_CACHE_HOME` | `~/.cache/sdmap` | `~/Library/Caches/sdmap` |
  | `data` | `XDG_DATA_HOME` | `~/.local/share/sdmap` | `~/Library/Application Support/sdmap` |
  | `state` | `XDG_STATE_HOME` | `~/.local/state/sdmap` | `~/Library/Application Support/sdmap` |
  | `log` | `XDG_STATE_HOME` | `~/.local/state/sdmap` | `~/Library/Logs/sdmap` |
  | `runtime` | `XDG_RUNTIME_DIR` | the `state` folder | `$TMPDIR/sdmap`, else the `state` folder |

  The runtime folder holds the token of a running server, so
  `XDG_RUNTIME_DIR` counts only if it is a directory of the user that only
  they can enter (mode 0700); otherwise the state
  folder stands in. The configuration stays in `~/.config` on macOS too,
  where command line tools keep it; the rest follows the folders of macOS,
  so that Time Machine leaves out the cache and the system may clear it.
  """

  @enforce_keys [:config, :cache, :data, :state, :log, :runtime]
  defstruct @enforce_keys

  @typedoc "The folders, as absolute paths."
  @type t :: %__MODULE__{
          config: Path.t(),
          cache: Path.t(),
          data: Path.t(),
          state: Path.t(),
          log: Path.t(),
          runtime: Path.t()
        }

  @typedoc "The operating systems whose conventions `resolve/2` knows."
  @type os :: :linux | :darwin

  @doc "The folders of this process, from its environment."
  @spec current() :: {:ok, t()} | {:error, String.t()}
  def current do
    os = if match?({:unix, :darwin}, :os.type()), do: :darwin, else: :linux
    resolve(System.get_env(), os)
  end

  @doc """
  The folders for the environment `env` on `os`. Without an absolute
  `HOME`, there are none.
  """
  @spec resolve(%{String.t() => String.t()}, os()) :: {:ok, t()} | {:error, String.t()}
  def resolve(env, os) do
    case absolute(env["HOME"]) do
      nil -> {:error, "HOME is not an absolute path, so SDMap has no folders for its files"}
      home -> {:ok, folders(env, home, os)}
    end
  end

  defp folders(env, home, :linux) do
    state = xdg(env, "XDG_STATE_HOME", Path.join(home, ".local/state"))

    %__MODULE__{
      config: xdg(env, "XDG_CONFIG_HOME", Path.join(home, ".config")),
      cache: xdg(env, "XDG_CACHE_HOME", Path.join(home, ".cache")),
      data: xdg(env, "XDG_DATA_HOME", Path.join(home, ".local/share")),
      state: state,
      log: state,
      runtime: runtime(env, home) || state
    }
  end

  defp folders(env, home, :darwin) do
    library = Path.join(home, "Library")
    state = xdg(env, "XDG_STATE_HOME", Path.join(library, "Application Support"))

    %__MODULE__{
      config: xdg(env, "XDG_CONFIG_HOME", Path.join(home, ".config")),
      cache: xdg(env, "XDG_CACHE_HOME", Path.join(library, "Caches")),
      data: xdg(env, "XDG_DATA_HOME", Path.join(library, "Application Support")),
      state: state,
      log: xdg(env, "XDG_STATE_HOME", Path.join(library, "Logs")),
      runtime: runtime(env, home) || tmp(env) || state
    }
  end

  defp xdg(env, variable, default), do: Path.join(absolute(env[variable]) || default, "sdmap")

  defp runtime(env, home) do
    with dir when dir != nil <- absolute(env["XDG_RUNTIME_DIR"]),
         {:ok, %File.Stat{type: :directory, mode: mode, uid: uid}} <- File.stat(dir),
         ^uid <- user(home),
         0o700 <- Bitwise.band(mode, 0o777) do
      Path.join(dir, "sdmap")
    else
      _ -> nil
    end
  end

  # The user this runs as: the owner of /proc/self on Linux, also in a
  # container that maps the user to another one, else the owner of HOME.
  defp user(home) do
    Enum.find_value(["/proc/self", home], fn path ->
      case File.stat(path) do
        {:ok, %File.Stat{uid: uid}} -> uid
        {:error, _} -> nil
      end
    end)
  end

  # $TMPDIR on macOS is a folder of the user's own.
  defp tmp(env) do
    case absolute(env["TMPDIR"]) do
      nil -> nil
      dir -> Path.join(dir, "sdmap")
    end
  end

  defp absolute("/" <> _ = path), do: Path.expand(path)
  defp absolute(_other), do: nil
end
