# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.KeptParts do
  @moduledoc """
  Keeps parts of what the analyzers find between builds, such as all that
  the classes of one application give: after a change to one of several
  applications, only what it gives is made again. An analyzer says what to
  keep, and what it depends on, with `keep` of `SdmapSdk.Analyzer.Input`.

      cache/
        part-<key>.bin    one for each part of the last build that analyzed

  The key is the digest of the code of SDMap (see `SdmapCore.MapCache.code/1`),
  the type of the analyzer and the key that the analyzer gives. The file
  starts with the SHA-256 of the rest, which is the part in Erlang's external
  term format, compressed. As with the map cache, decoding it creates no
  atoms and no functions, and a file that cannot be used counts as missing.

  A part is encoded where it is made, and written beside the build.
  `finish/1` waits for that and removes the parts that this build did not use.
  """

  alias SdmapCore.{MapCache, OutputCache}
  alias SdmapSpec.CanonicalJson

  @file_name ~r/\Apart-[0-9a-f]{64}\.bin(\.\d+\.tmp)?\z/

  @opaque t :: %{dir: Path.t(), code: String.t(), read?: boolean(), used: :ets.table()}

  @doc """
  The parts in the cache in `dir`, for the code of SDMap `code`. With
  `read?` false, each part is made again, and replaces the one there is.
  """
  @spec open(Path.t(), [[String.t()]], boolean()) :: t()
  def open(dir, code, read?) do
    %{
      dir: dir,
      code: digest(CanonicalJson.encode!(code)),
      read?: read?,
      used: :ets.new(:sdmap_kept_parts, [:set, :public])
    }
  end

  @doc """
  What `make` gives, taken from the cache if the analyzer `type` has kept it
  there for `key`.
  """
  @spec keep(t(), String.t(), term(), (-> part)) :: part when part: term()
  def keep(parts, type, key, make) do
    name = file_name(parts, type, key)
    :ets.insert(parts.used, {name, nil})

    case if(parts.read?, do: read(Path.join(parts.dir, name)), else: :miss) do
      {:ok, part} ->
        part

      :miss ->
        part = make.()
        body = :erlang.term_to_binary(part)
        # The process gets the binary without a copy.
        :ets.insert(parts.used, {name, spawn(fn -> write(parts.dir, name, body) end)})
        part
    end
  end

  @doc "Waits until all parts are written, and removes the others."
  @spec finish(t()) :: :ok
  def finish(parts) do
    used = :ets.tab2list(parts.used)
    for {_name, pid} when pid != nil <- used, do: await(pid)
    names = Map.new(used)

    with {:ok, found} <- File.ls(parts.dir) do
      for name <- found, own_file?(name), not is_map_key(names, name) do
        _ = File.rm(Path.join(parts.dir, name))
      end
    end

    :ets.delete(parts.used)
    :ok
  end

  @doc "Whether `name` is the name of a file of this cache, for `sdmap clean`."
  @spec own_file?(String.t()) :: boolean()
  def own_file?(name), do: Regex.match?(@file_name, name)

  defp await(pid) do
    ref = Process.monitor(pid)

    receive do
      {:DOWN, ^ref, _, _, _} -> :ok
    end
  end

  defp file_name(parts, type, key) do
    key = digest(:erlang.term_to_binary({parts.code, type, key}, [:deterministic]))
    "part-#{Base.encode16(key, case: :lower)}.bin"
  end

  defp read(path) do
    with {:ok, <<digest::binary-size(32), packed::binary>>} <- File.read(path),
         ^digest <- digest(packed) do
      {:ok, packed |> :erlang.binary_to_term([:safe]) |> :erlang.binary_to_term([:safe])}
    else
      _ -> :miss
    end
  rescue
    ArgumentError -> :miss
  end

  # A failure is ignored: the next build makes the part again.
  defp write(dir, name, body) do
    packed = :erlang.term_to_binary(body, compressed: 1)
    OutputCache.write(dir, Path.join(dir, name), [digest(packed), packed])
    MapCache.ignore_file(dir)
  end

  defp digest(content), do: :crypto.hash(:sha256, content)
end
