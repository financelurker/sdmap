# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFiles.ZipTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapFiles.Zip

  doctest Zip

  defp zip(files) do
    {:ok, {_, bytes}} =
      :zip.create(
        ~c"t.zip",
        for({name, content} <- files, do: {String.to_charlist(name), content}),
        [:memory]
      )

    bytes
  end

  # Writes a ZIP of stored entries by hand, for layouts that :zip does
  # not write. Options: * `prefix`: bytes before the archive, such as a
  # launch script * `absolute`: whether offsets count from the start of
  # the file (as Spring Boot 2.2 and later write them) instead of the
  # archive * `zip64`: whether to write ZIP64 records, with every 32-bit
  # size and offset saturated
  defp stored_zip(files, opts) do
    prefix = Keyword.get(opts, :prefix, "")
    zip64 = Keyword.get(opts, :zip64, false)
    base = if Keyword.get(opts, :absolute, false), do: byte_size(prefix), else: 0
    max = 0xFFFFFFFF

    {locals, centrals, _} =
      Enum.reduce(files, {[], [], 0}, fn {name, content}, {locals, centrals, pos} ->
        crc = :erlang.crc32(content)
        size = byte_size(content)
        {size32, offset32} = if zip64, do: {max, max}, else: {size, base + pos}

        local_extra =
          if zip64,
            do: <<1::16-little, 16::16-little, size::64-little, size::64-little>>,
            else: ""

        local =
          <<0x04034B50::32-little, 45::16-little, 0::16, 0::16, 0::32, crc::32-little,
            size32::32-little, size32::32-little, byte_size(name)::16-little,
            byte_size(local_extra)::16-little>> <> name <> local_extra <> content

        extra =
          if zip64,
            do:
              <<1::16-little, 24::16-little, size::64-little, size::64-little,
                base + pos::64-little>>,
            else: ""

        central =
          <<0x02014B50::32-little, 45::16-little, 45::16-little, 0::16, 0::16, 0::32,
            crc::32-little, size32::32-little, size32::32-little, byte_size(name)::16-little,
            byte_size(extra)::16-little, 0::16, 0::16, 0::16, 0::32, offset32::32-little>> <>
            name <> extra

        {[local | locals], [central | centrals], pos + byte_size(local)}
      end)

    body = IO.iodata_to_binary(Enum.reverse(locals))
    cd = IO.iodata_to_binary(Enum.reverse(centrals))
    n = length(files)
    cd_offset = base + byte_size(body)
    record_offset = cd_offset + byte_size(cd)

    tail =
      if zip64 do
        <<0x06064B50::32-little, 44::64-little, 45::16-little, 45::16-little, 0::32, 0::32,
          n::64-little, n::64-little, byte_size(cd)::64-little, cd_offset::64-little,
          0x07064B50::32-little, 0::32, record_offset::64-little, 1::32-little,
          0x06054B50::32-little, 0::16, 0::16, 0xFFFF::16-little, 0xFFFF::16-little,
          max::32-little, max::32-little, 0::16>>
      else
        <<0x06054B50::32-little, 0::16, 0::16, n::16-little, n::16-little,
          byte_size(cd)::32-little, cd_offset::32-little, 0::16>>
      end

    prefix <> body <> cd <> tail
  end

  test "skips unsafe names and reports them" do
    bytes =
      zip([{"ok.txt", "a"}, {"../evil.txt", "b"}, {"x/../../evil.txt", "c"}, {"a\\b.txt", "d"}])

    assert {:ok, [%{name: "ok.txt"}], problems} = Zip.entries(bytes)

    assert Enum.sort(Enum.map(problems, &elem(&1, 1))) == [
             :unsafe_name,
             :unsafe_name,
             :unsafe_name
           ]
  end

  test "stops decompression bombs and oversized entries" do
    zeros = :binary.copy(<<0>>, 4 * 1_048_576)
    bytes = zip([{"bomb.bin", zeros}, {"small.txt", "x"}])

    # Deflate reaches about 1:1000 at most; the default limit is that ratio.
    assert {:ok, [_, _], []} = Zip.entries(bytes)

    assert {:ok, [%{name: "small.txt"}], [{"bomb.bin", :compression_ratio_too_high}]} =
             Zip.entries(bytes, %{Zip.default_limits() | max_ratio: 100})

    limits = %{Zip.default_limits() | max_entry_size: 10, max_ratio: 1_000_000}

    assert {:ok, [%{name: "small.txt"}], [{"bomb.bin", :entry_too_large}]} =
             Zip.entries(bytes, limits)

    limits = %{Zip.default_limits() | max_total_size: 10, max_ratio: 1_000_000}
    assert {:error, :archive_too_large} = Zip.entries(bytes, limits)

    assert {:error, :too_many_entries} =
             Zip.entries(bytes, %{Zip.default_limits() | max_entries: 1})
  end

  test "detects lying sizes and corrupted data" do
    bytes = zip([{"a.txt", String.duplicate("hello ", 100)}])
    {:ok, [entry], []} = Zip.entries(bytes)
    assert {:error, :size_mismatch} = Zip.read(bytes, %{entry | size: 10})
    assert {:error, :crc_mismatch} = Zip.read(bytes, %{entry | crc: entry.crc + 1})
    assert {:error, :corrupt_local_header} = Zip.read(bytes, %{entry | offset: byte_size(bytes)})
  end

  test "rejects what is not a ZIP" do
    assert {:error, :not_a_zip} = Zip.entries("hello")

    jar =
      zip([{"a/b.txt", String.duplicate("text ", 200)}, {"c.bin", <<0, 1, 2>>}, {"d.txt", ""}])

    assert {:error, _} = Zip.entries(binary_part(jar, 0, byte_size(jar) - 30))
  end

  @script ~s(#!/bin/bash\n# launch script\nexec java -jar "$0" "$@"\n)
  @files [{"a.txt", "hello"}, {"dir/b.bin", <<0, 1, 2, 255>>}, {"empty", ""}]

  defp contents(bytes) do
    {:ok, entries, []} = Zip.entries(bytes)
    for e <- entries, do: {e.name, elem(Zip.read(bytes, e), 1)}
  end

  test "reads an archive behind a launch script, with offsets relative to the archive" do
    jar =
      zip([{"a/b.txt", String.duplicate("text ", 200)}, {"c.bin", <<0, 1, 2>>}, {"d.txt", ""}])

    assert contents(@script <> jar) == contents(jar)
    assert contents(stored_zip(@files, prefix: @script)) == Enum.sort(@files)
  end

  test "reads an archive behind a launch script, with offsets relative to the file" do
    assert contents(stored_zip(@files, prefix: @script, absolute: true)) == Enum.sort(@files)
  end

  test "reads ZIP64 archives, also behind a launch script" do
    for prefix <- ["", @script], absolute <- [false, true] do
      bytes = stored_zip(@files, prefix: prefix, absolute: absolute, zip64: true)
      assert contents(bytes) == Enum.sort(@files)
    end
  end

  test "applies the limits to ZIP64 archives" do
    bytes = stored_zip(@files, zip64: true)

    assert {:error, :too_many_entries} =
             Zip.entries(bytes, %{Zip.default_limits() | max_entries: 2})

    assert {:ok, [%{name: "dir/b.bin"}, %{name: "empty"}], [{"a.txt", :entry_too_large}]} =
             Zip.entries(bytes, %{Zip.default_limits() | max_entry_size: 4})
  end

  test "rejects a ZIP64 locator that points nowhere" do
    bytes = stored_zip(@files, zip64: true)
    # Break the signature of the ZIP64 end record (56 + 20 + 22 bytes from the end).
    pos = byte_size(bytes) - 98
    broken = binary_part(bytes, 0, pos) <> "XXXX" <> binary_part(bytes, pos + 4, 94)
    assert {:error, :corrupt_zip64_end} = Zip.entries(broken)
  end

  property "never raises on damaged archives" do
    jar =
      zip([{"a/b.txt", String.duplicate("text ", 200)}, {"c.bin", <<0, 1, 2>>}, {"d.txt", ""}])

    check all(pos <- integer(0..(byte_size(jar) - 1)), byte <- integer(0..255), max_runs: 300) do
      damaged =
        binary_part(jar, 0, pos) <>
          <<byte>> <> binary_part(jar, pos + 1, byte_size(jar) - pos - 1)

      case Zip.entries(damaged) do
        {:ok, entries, _} -> Enum.each(entries, &Zip.read(damaged, &1))
        {:error, _} -> :ok
      end
    end
  end
end
