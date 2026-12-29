# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Zip do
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

  ZIP64 archives are read: the ZIP64 end of central directory record and
  the ZIP64 extra field of entries whose sizes or offset do not fit in 32
  bits. The limits apply to them as to any other archive.

  Data may precede the archive, such as the launch script of a fully
  executable Spring Boot JAR. Some tools record the archive's offsets from
  the start of the file, others from the start of the archive; where the
  central directory is not at its recorded offset, all offsets are shifted
  by the length of the prefix, as Java and Info-ZIP do.
  """

  import Bitwise

  @eocd_sig 0x06054B50
  @zip64_eocd_sig 0x06064B50
  @zip64_locator_sig 0x07064B50
  @zip64_extra 0x0001
  @max32 0xFFFFFFFF
  @cd_sig 0x02014B50
  @local_sig 0x04034B50
  @one_mib 1_048_576

  alias SdmapSdk.Diagnostic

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
  The limits that an analyzer's `options` set, by their names, and the
  default ones for the others.

      iex> SdmapJavaArchive.Zip.limits(%{"max_ratio" => 5, "locations" => []}).max_ratio
      5
  """
  @spec limits(%{String.t() => term()}) :: limits()
  def limits(options),
    do: Map.new(@default_limits, fn {k, v} -> {k, Map.get(options, Atom.to_string(k), v)} end)

  @doc """
  Lists the file entries of an archive, sorted by name, without directory
  entries, and the problems of skipped entries.
  """
  @spec entries(binary(), limits()) :: {:ok, [entry()], [problem()]} | {:error, atom()}
  def entries(archive, limits \\ @default_limits) when is_binary(archive) do
    with {:ok, count, cd, shift} <- central_directory(archive),
         :ok <- check(count <= limits.max_entries, :too_many_entries),
         {:ok, raw} <- parse_entries(cd, count, shift, 0, []) do
      {entries, problems} = classify(raw, limits)
      total = entries |> Enum.map(& &1.size) |> Enum.sum()

      with :ok <- check(total <= limits.max_total_size, :archive_too_large) do
        {:ok, entries, problems}
      end
    end
  end

  @doc "`entries/2` with a diagnostic at `location` if the archive cannot be read."
  @spec open(binary(), limits(), map()) ::
          {:ok, [entry()], [problem()]} | {:error, Diagnostic.t()}
  def open(archive, limits, location) do
    with {:error, reason} <- entries(archive, limits),
         do: {:error, Diagnostic.error(:invalid_jar, "cannot read the JAR: #{reason}", location)}
  end

  @doc """
  Where an application's own classes and resources start in an archive
  with the layout `layout` (the attribute `layout` of its artifact): the
  folder of a Spring Boot JAR or a WAR, `""` for a plain JAR, or `nil` for
  an EAR, which holds them in its modules.

      iex> SdmapJavaArchive.Zip.classpath_root("spring-boot")
      "BOOT-INF/classes/"
      iex> SdmapJavaArchive.Zip.classpath_root("ear")
      nil
  """
  @spec classpath_root(String.t() | nil) :: String.t() | nil
  def classpath_root("spring-boot"), do: "BOOT-INF/classes/"
  def classpath_root("war"), do: "WEB-INF/classes/"
  def classpath_root("ear"), do: nil
  def classpath_root(_layout), do: ""

  @doc """
  The path of an entry `name` as a file of the application, given the
  prefix of the classpath root (`classpath_root/1`), or `nil` if it is none
  of the application's own files: below the prefix, without class files,
  Maven metadata and the manifest; in a WAR also `/` and the path of what
  lies outside `WEB-INF/classes/`, `WEB-INF/lib/` and `META-INF/`.

      iex> SdmapJavaArchive.Zip.file_path("BOOT-INF/classes/templates/a.html", "BOOT-INF/classes/")
      "templates/a.html"
      iex> SdmapJavaArchive.Zip.file_path("BOOT-INF/classes/io/A.class", "BOOT-INF/classes/")
      nil
      iex> SdmapJavaArchive.Zip.file_path("static/index.html", "WEB-INF/classes/")
      "/static/index.html"
      iex> SdmapJavaArchive.Zip.file_path("WEB-INF/lib/a.jar", "WEB-INF/classes/")
      nil
      iex> SdmapJavaArchive.Zip.file_path("META-INF/MANIFEST.MF", "")
      nil
  """
  @spec file_path(String.t(), String.t()) :: String.t() | nil
  def file_path(name, prefix) do
    path = String.replace_prefix(name, prefix, "")

    cond do
      String.starts_with?(name, prefix) and own_file?(path, prefix) -> path
      prefix == "WEB-INF/classes/" and web_file?(name) -> "/" <> name
      true -> nil
    end
  end

  defp web_file?(name) do
    not String.starts_with?(name, ["WEB-INF/classes/", "WEB-INF/lib/", "META-INF/"]) and
      not String.ends_with?(name, ".class")
  end

  defp own_file?(path, prefix) do
    not String.ends_with?(path, ".class") and
      not String.starts_with?(path, "META-INF/maven/") and
      path != "META-INF/MANIFEST.MF" and
      (prefix != "" or not String.starts_with?(path, ["BOOT-INF/", "WEB-INF/"]))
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
  # comment length reaches exactly to the end. Returns the entry count, the
  # central directory, and the shift to add to every recorded offset.
  defp central_directory(archive) do
    size = byte_size(archive)
    start = max(size - 65_557, 0)
    tail = binary_part(archive, start, size - start)

    case find_eocd(tail) do
      nil -> {:error, :not_a_zip}
      pos -> directory(archive, start + pos)
    end
  end

  defp directory(archive, eocd_pos) do
    <<_::32, _disk::16, _cd_disk::16, _here::16-little, count::16-little, cd_size::32-little,
      cd_offset::32-little, _::binary>> = binary_part(archive, eocd_pos, 22)

    classic = %{count: count, cd_size: cd_size, cd_offset: cd_offset, cd_end: eocd_pos}

    with {:ok, e} <- zip64_end(archive, eocd_pos, classic),
         # The central directory ends where the (ZIP64) end record starts.
         shift = e.cd_end - e.cd_size - e.cd_offset,
         :ok <- check(shift >= 0, :truncated) do
      {:ok, e.count, binary_part(archive, e.cd_end - e.cd_size, e.cd_size), shift}
    end
  end

  # A ZIP64 end of central directory locator right before the end record
  # points to the ZIP64 end record, whose values replace the 16- and 32-bit
  # ones. The locator's offset is subject to the same shift as all others,
  # so the record is looked for there and right before the locator.
  defp zip64_end(archive, eocd_pos, classic) when eocd_pos >= 20 do
    case binary_part(archive, eocd_pos - 20, 20) do
      <<@zip64_locator_sig::32-little, _disk::32, offset::64-little, _disks::32>> ->
        locator = eocd_pos - 20

        [offset, locator - 56]
        |> Enum.uniq()
        |> Enum.find_value({:error, :corrupt_zip64_end}, &zip64_record(archive, &1, locator))

      _ ->
        {:ok, classic}
    end
  end

  defp zip64_end(_archive, _eocd_pos, classic), do: {:ok, classic}

  defp zip64_record(archive, pos, locator) when pos >= 0 and pos + 56 <= locator do
    case binary_part(archive, pos, 56) do
      <<@zip64_eocd_sig::32-little, rest_size::64-little, _made::16, _need::16, _disk::32,
        _cd_disk::32, _here::64-little, count::64-little, cd_size::64-little,
        cd_offset::64-little>>
      when pos + 12 + rest_size == locator ->
        {:ok, %{count: count, cd_size: cd_size, cd_offset: cd_offset, cd_end: pos}}

      _ ->
        nil
    end
  end

  defp zip64_record(_archive, _pos, _locator), do: nil

  defp find_eocd(tail) do
    tail
    |> :binary.matches(<<@eocd_sig::32-little>>)
    |> Enum.reverse()
    |> Enum.find_value(fn {pos, _} ->
      case binary_part(tail, pos, byte_size(tail) - pos) do
        <<@eocd_sig::32-little, _::binary-size(16), clen::16-little, comment::binary>>
        when byte_size(comment) == clen ->
          pos

        _ ->
          nil
      end
    end)
  end

  defp parse_entries(_cd, 0, _shift, _index, acc), do: {:ok, Enum.reverse(acc)}

  defp parse_entries(
         <<@cd_sig::32-little, _made::16, _need::16, flags::16-little, method::16-little,
           _time::16, _date::16, crc::32-little, csize::32-little, usize::32-little,
           nlen::16-little, elen::16-little, clen::16-little, _disk::16, _iattr::16, _eattr::32,
           offset::32-little, name::binary-size(nlen), extra::binary-size(elen),
           _comment::binary-size(clen), rest::binary>>,
         count,
         shift,
         index,
         acc
       ) do
    {usize, csize, offset} = zip64_values(extra, usize, csize, offset)

    raw = %{
      index: index,
      name: name,
      flags: flags,
      method: method,
      crc: crc,
      compressed_size: csize,
      size: usize,
      offset: offset + shift
    }

    parse_entries(rest, count - 1, shift, index + 1, [raw | acc])
  end

  defp parse_entries(_cd, _count, _shift, _index, _acc), do: {:error, :corrupt_central_directory}

  # The ZIP64 extra field holds, in this order, the uncompressed size, the
  # compressed size and the offset, each only if its 32-bit field is
  # saturated. Without the field, the saturated values stay; the size limits
  # then skip the entry.
  defp zip64_values(extra, usize, csize, offset) do
    if @max32 in [usize, csize, offset] do
      case extra_field(extra, @zip64_extra) do
        nil ->
          {usize, csize, offset}

        data ->
          {usize, data} = take64(data, usize)
          {csize, data} = take64(data, csize)
          {offset, _data} = take64(data, offset)
          {usize, csize, offset}
      end
    else
      {usize, csize, offset}
    end
  end

  defp take64(<<value::64-little, rest::binary>>, @max32), do: {value, rest}
  defp take64(data, value), do: {value, data}

  defp extra_field(<<id::16-little, len::16-little, data::binary-size(len), rest::binary>>, want),
    do: if(id == want, do: data, else: extra_field(rest, want))

  defp extra_field(_extra, _want), do: nil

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
      not String.valid?(r.name, :fast_ascii) -> {r.index, :invalid_name_encoding}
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
