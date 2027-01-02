# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Connector do
  @moduledoc """
  Behaviour of connectors: plugins that read a source during acquire.

  A connector is the only kind of plugin that may read outside the snapshot,
  such as files or, if the configuration allows it, the network. It returns
  the items it read; SDMap stores them in the snapshot with their provenance.
  A connector whose source has several parts, or that has warnings, returns
  an `SdmapSdk.Acquisition`. A connector that stores files inside an item,
  such as the entries of an archive, says how to read them
  (`c:file_reader/1`).

  In mode `:pinned`, the connector MUST return an error if the source, with
  all its parts, does not match `revision`. Mode `:frozen` sources are not
  passed to connectors.
  """

  alias SdmapSdk.{Acquisition, Diagnostic, Item, Source}

  @doc "The source type this connector handles, as used in the configuration."
  @callback type() :: String.t()

  @doc "The SDK version the connector was written for. See `SdmapSdk.compatible?/1`."
  @callback sdk_version() :: String.t()

  @doc """
  Checks the source's `options` from the configuration. Errors carry JSON
  Pointers relative to the options object.
  """
  @callback validate_options(options :: map()) :: :ok | {:error, [SdmapSpec.error()]}

  @doc "Reads the source and returns its items, and parts if it has any, in any order."
  @callback acquire(Source.t()) ::
              {:ok, [Item.t()] | Acquisition.t()}
              | {:error, Diagnostic.t()}

  @typedoc "Reads an item of the source's snapshot by its key."
  @type read_item :: (String.t() -> {:ok, binary()} | {:error, Diagnostic.t()})

  @typedoc """
  Reads a file of the source by its path, the `path` that an analyzer
  records for a file element such as a `resource_file`.
  """
  @type file_reader :: (String.t() -> {:ok, binary()} | {:error, Diagnostic.t()})

  @doc """
  Opens the source's snapshot for reading its files, given a function that
  reads an item of it: for a source whose files are inside an item, such
  as the entries of an archive. The connector knows how it stored them;
  analyzers then read a file through `SdmapSdk.Analyzer.file_reader/2`
  without knowing how the source packs it.

  It is a pure function of the items it reads through `read_item`: it
  MUST NOT read files, the network or the environment. An analyzer opens
  a source once and reads all the files it needs through the function it
  gets. Without this callback, the file `path` is the item of that key.
  """
  @callback file_reader(read_item()) :: {:ok, file_reader()} | {:error, Diagnostic.t()}

  @typedoc """
  What a connector found in a project folder: a `name` for the project, as
  the source names it, such as the `artifactId` of a POM, and the `options`
  of a source of the connector's type that reads it, with paths relative to
  the folder.
  """
  @type detection :: %{name: String.t(), options: map()}

  @doc """
  Looks whether the project folder `root` (an absolute path) holds a source
  of this connector's type, such as a Maven project or a built release, so
  that a project can be set up without writing its configuration by hand.

  Like `c:acquire/1`, it only reads: files of `root`, never outside it,
  following no symbolic link, and never runs or loads what it reads. It
  returns `:none` for a folder that holds no such source or that it cannot
  read. Without this callback, the connector finds nothing.
  """
  @callback detect(root :: Path.t()) :: {:ok, detection()} | :none

  @optional_callbacks file_reader: 1, detect: 1

  @doc "The SHA-256 digest of a file's content in lower case hex, read in parts."
  @spec digest(Path.t()) :: {:ok, String.t()} | {:error, File.posix()}
  def digest(file) do
    hash =
      file
      |> File.stream!(65_536)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    {:ok, Base.encode16(hash, case: :lower)}
  rescue
    e in File.Error -> {:error, e.reason}
  end

  @doc """
  The item of a whole file: `key` and `origin` as given, and the revision
  `sha256:<digest of the file>`.
  """
  @spec file_item(Path.t(), String.t(), String.t()) :: {:ok, Item.t()} | {:error, File.posix()}
  def file_item(file, key, origin) do
    with {:ok, digest} <- digest(file) do
      {:ok,
       %Item{key: key, content: {:file, file}, origin: origin, revision: "sha256:" <> digest}}
    end
  end

  @doc """
  The size of the regular file `key` below the folder `root`. A symbolic
  link on the way to it is not followed, but an error (`:symlink`), since it
  may lead out of the folder.
  """
  @spec regular_file(Path.t(), Path.t()) ::
          {:ok, non_neg_integer()} | {:error, :symlink | :not_a_file | File.posix()}
  def regular_file(root, key) do
    key
    |> Path.split()
    |> Enum.scan(&Path.join(&2, &1))
    |> Enum.reduce_while({:error, :enoent}, fn path, _ ->
      case File.lstat(Path.join(root, path)) do
        {:ok, %File.Stat{type: :symlink}} -> {:halt, {:error, :symlink}}
        {:ok, %File.Stat{type: :regular, size: size}} -> {:cont, {:ok, size}}
        {:ok, _} -> {:cont, {:error, :not_a_file}}
        error -> {:halt, error}
      end
    end)
  end

  @doc """
  The revision of a source of several items whose revisions are `sha256:`
  digests: `sha256:` and the digest of the lines `<digest> <key>`, sorted by
  key. The key of an item of a part is `<part>/<key>`.
  """
  @spec revision([Item.t()] | Acquisition.t()) :: String.t()
  def revision(%Acquisition{items: items, parts: parts}) do
    of_parts = for p <- parts, i <- p.items, do: %{i | key: "#{p.name}/#{i.key}"}
    revision(of_parts ++ items)
  end

  def revision(items) do
    lines =
      for %{key: key, revision: "sha256:" <> digest} <- Enum.sort_by(items, & &1.key),
          do: [digest, " ", key, "\n"]

    "sha256:" <> SdmapSpec.Id.digest(lines)
  end

  @doc """
  Checks that what was read has the revision that the configuration pins, if
  the source is in mode `:pinned`. `what` names the source in the message,
  such as `"project"`.
  """
  @spec check_revision(Source.t(), String.t(), String.t(), map()) ::
          :ok | {:error, Diagnostic.t()}
  def check_revision(%{mode: :pinned, revision: pinned}, revision, what, location)
      when pinned != revision do
    message = "the #{what} does not match the pinned revision (it is #{revision})"
    {:error, Diagnostic.error(:revision_mismatch, message, location)}
  end

  def check_revision(_source, _revision, _what, _location), do: :ok
end
