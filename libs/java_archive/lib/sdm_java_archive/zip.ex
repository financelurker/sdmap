# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive.Zip do
  @moduledoc """
  Reads ZIP archives (and so JARs) from memory, defensively.

  Archives are untrusted input. This reader never writes entries to disk, and
  it enforces limits against oversized archives and decompression bombs:

    * `max_entries`: entries in the central directory
    * `max_entry_size`: uncompressed bytes of one entry
    * `max_total_size`: uncompressed bytes of all entries together
    * `max_ratio`: uncompressed to compressed size of an entry larger than
      1 MiB

  An entry is skipped with a reported problem when its name is unsafe (an
  absolute path, a `..` segment, a backslash or a NUL byte), not valid UTF-8,
  duplicated, encrypted, compressed with a method other than stored or
  deflate, or over a per-entry limit. A broken archive as a whole is an
  error. Decompression stops as soon as an entry exceeds its declared size,
  and every entry's CRC-32 is checked.

  ZIP64 archives are not supported yet.
  """

  import Bitwise

  @eocd_sig 0x06054B50
  @cd_sig 0x02014B50
  @local_sig 0x04034B50
  @one_mib 1_048_576

  @default_limits %{
    max_entries: 100_000,
    max_entry_size: 64 * @one_mib,
    max_total_size: 2048 * @one_mib,
    max_ratio: 1000
  }

  @typedoc "Limits, see the module documentation."
  @type limits :: %{
          max_entries: pos_integer(),
          max_entry_size: pos_integer(),
          max_total_size: pos_integer(),
          max_ratio: pos_integer()
        }

  @typedoc "An entry of the central directory."
  @type entry :: %{
          name: String.t(),
          method: 0 | 8,
          crc: non_neg_integer(),
          compressed_size: non_neg_integer(),
          size: non_neg_integer(),
          offset: non_neg_integer()
        }

  @typedoc "Why an entry was skipped, with its name (or index, if the name is unusable)."
  @type problem :: {String.t() | non_neg_integer(), atom()}

  @doc "The default limits."
  @spec default_limits() :: limits()
  def default_limits, do: @default_limits

  @doc """
  Lists the file entries of an archive, sorted by name, without directory
  entries, and the problems of skipped entries.
  """
  @spec entries(binary(), limits()) :: {:ok, [entry()], [problem()]} | {:error, atom()}
  def entries(archive, limits \\ @default_limits) when is_binary(archive) do
    with {:ok, count, cd} <- central_directory(archive),
         :ok <- check(count <= limits.max_entries, :too_many_entries),
         {:ok, raw} <- parse_entries(cd, count, []) do
      {entries, problems} = classify(raw, limits)
      total = entries |> Enum.map(& &1.size) |> Enum.sum()

      with :ok <- check(total <= limits.max_total_size, :archive_too_large) do
        {:ok, entries, problems}
      end
    end
  end

  @doc "Reads the uncompressed content of an entry and checks its CRC-32."
  @spec read(binary(), entry()) :: {:ok, binary()} | {:error, atom()}
  def read(archive, entry) do
    with {:ok, data} <- compressed_data(archive, entry),
         {:ok, content} <- decompress(entry.method, data, entry.size),
         :ok <- check(byte_size(content) == entry.size, :size_mismatch),
         :ok <- check(:erlang.crc32(content) == entry.crc, :crc_mismatch) do
      {:ok, content}
    end
  end

  # The end of central directory record sits in the last 65,557 bytes
  # (22 bytes plus a comment of up to 65,535). Take the last signature whose
  # comment length reaches exactly to the end.
  defp central_directory(archive) do
    size = byte_size(archive)
    start = max(size - 65_557, 0)
    tail = binary_part(archive, start, size - start)

    eocd = find_eocd(tail)

    case eocd do
      nil ->
        {:error, :not_a_zip}

      <<_::32, _disk::16, _cd_disk::16, _here::16-little, count::16-little, cd_size::32-little,
        cd_offset::32-little, _::binary>> ->
        cond do
          count == 0xFFFF or cd_size == 0xFFFFFFFF or cd_offset == 0xFFFFFFFF ->
            {:error, :zip64_unsupported}

          cd_offset + cd_size > size ->
            {:error, :truncated}

          true ->
            {:ok, count, binary_part(archive, cd_offset, cd_size)}
        end
    end
  end

  defp find_eocd(tail) do
    tail
    |> :binary.matches(<<@eocd_sig::32-little>>)
    |> Enum.reverse()
    |> Enum.find_value(fn {pos, _} ->
      case binary_part(tail, pos, byte_size(tail) - pos) do
        <<@eocd_sig::32-little, _::binary-size(16), clen::16-little, comment::binary>>
        when byte_size(comment) == clen ->
          binary_part(tail, pos, 22)

        _ ->
          nil
      end
    end)
  end

  defp parse_entries(_cd, 0, acc), do: {:ok, Enum.reverse(acc)}

  defp parse_entries(
         <<@cd_sig::32-little, _made::16, _need::16, flags::16-little, method::16-little,
           _time::16, _date::16, crc::32-little, csize::32-little, usize::32-little,
           nlen::16-little, elen::16-little, clen::16-little, _disk::16, _iattr::16, _eattr::32,
           offset::32-little, name::binary-size(nlen), _extra::binary-size(elen),
           _comment::binary-size(clen), rest::binary>>,
         count,
         acc
       ) do
    raw = %{
      index: length(acc),
      name: name,
      flags: flags,
      method: method,
      crc: crc,
      compressed_size: csize,
      size: usize,
      offset: offset
    }

    parse_entries(rest, count - 1, [raw | acc])
  end

  defp parse_entries(_cd, _count, _acc), do: {:error, :corrupt_central_directory}

  defp classify(raw, limits) do
    {entries, problems, _seen} =
      Enum.reduce(raw, {[], [], MapSet.new()}, fn r, {entries, problems, seen} ->
        case problem(r, seen, limits) do
          :directory -> {entries, problems, seen}
          nil -> {[entry(r) | entries], problems, MapSet.put(seen, r.name)}
          {key, reason} -> {entries, [{key, reason} | problems], MapSet.put(seen, r.name)}
        end
      end)

    {Enum.sort_by(entries, & &1.name), Enum.sort(problems)}
  end

  defp problem(r, seen, limits) do
    cond do
      not String.valid?(r.name) -> {r.index, :invalid_name_encoding}
      unsafe_name?(r.name) -> {r.index, :unsafe_name}
      String.ends_with?(r.name, "/") -> :directory
      MapSet.member?(seen, r.name) -> {r.name, :duplicate_name}
      true -> content_problem(r, limits)
    end
  end

  defp content_problem(r, limits) do
    cond do
      (r.flags &&& 1) == 1 -> {r.name, :encrypted}
      r.method not in [0, 8] -> {r.name, :unsupported_method}
      r.size > limits.max_entry_size -> {r.name, :entry_too_large}
      bomb?(r, limits) -> {r.name, :compression_ratio_too_high}
      true -> nil
    end
  end

  defp bomb?(%{size: size, compressed_size: csize}, %{max_ratio: ratio}),
    do: size > @one_mib and size > csize * ratio

  defp unsafe_name?(name) do
    name == "" or String.starts_with?(name, "/") or String.contains?(name, ["\\", <<0>>]) or
      ".." in String.split(name, "/")
  end

  defp entry(r), do: Map.take(r, [:name, :method, :crc, :compressed_size, :size, :offset])

  defp compressed_data(archive, %{offset: offset, compressed_size: csize}) do
    with true <- offset + 30 <= byte_size(archive),
         <<@local_sig::32-little, _::binary-size(22), nlen::16-little, elen::16-little>> <-
           binary_part(archive, offset, 30),
         start = offset + 30 + nlen + elen,
         true <- start + csize <= byte_size(archive) do
      {:ok, binary_part(archive, start, csize)}
    else
      _ -> {:error, :corrupt_local_header}
    end
  end

  defp decompress(0, data, _size), do: {:ok, data}

  defp decompress(8, data, size) do
    z = :zlib.open()

    try do
      :ok = :zlib.inflateInit(z, -15)
      inflate(z, :zlib.safeInflate(z, data), size, [], 0)
    rescue
      ErlangError -> {:error, :corrupt_data}
    after
      :zlib.close(z)
    end
  end

  # Inflates chunk by chunk and stops once the output exceeds the declared
  # size, so a lying header cannot make us inflate a bomb.
  defp inflate(z, {status, out}, size, acc, total) do
    total = total + IO.iodata_length(out)

    cond do
      total > size -> {:error, :size_mismatch}
      status == :finished -> {:ok, IO.iodata_to_binary(Enum.reverse([out | acc]))}
      true -> inflate(z, :zlib.safeInflate(z, []), size, [out | acc], total)
    end
  end

  defp check(true, _reason), do: :ok
  defp check(false, reason), do: {:error, reason}
end
