# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.DeliveryTest do
  use ExUnit.Case, async: true

  import SdmapBeamAnalyzer.TestHelper

  alias SdmapBeamAnalyzer.{Analyzer, Connector}
  alias SdmapSdk.{Acquisition, Source}

  doctest SdmapBeamAnalyzer.Delivery

  @moduletag :tmp_dir

  defp acquire(dir, path) do
    source = %Source{
      id: "app",
      type: "otp_release",
      mode: :refreshed,
      base_dir: dir,
      options: %{"path" => path}
    }

    with {:ok, items} when is_list(items) <- Connector.acquire(source),
         do: {:ok, %Acquisition{items: items}}
  end

  # The bytes of the items by their keys.
  defp contents(%Acquisition{items: items}) do
    Map.new(items, fn
      %{key: key, content: {:binary, bytes}} -> {key, bytes}
      %{key: key, content: {:file, file}} -> {key, File.read!(file)}
    end)
  end

  defp map(acquisition) do
    {:ok, contribution} = Analyzer.analyze(input(contents(acquisition)))
    contribution
  end

  defp artifact(contribution), do: Enum.find(contribution.elements, &(&1.type == "artifact"))

  # All but the artifact, and the files, whose paths differ.
  defp rest(contribution) do
    {Enum.reject(contribution.elements, &(&1.type in ["artifact", "resource_file"])),
     contribution.links}
  end

  defp folder(dir, name, files) do
    for {path, bytes} <- files do
      file = Path.join([dir, name, path])
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, bytes)
    end
  end

  defp zip(files) do
    {:ok, {_, bytes}} =
      :zip.create(~c"t", for({n, b} <- files, do: {String.to_charlist(n), b}), [:memory])

    bytes
  end

  defp tar(dir, files, opts \\ [:compressed]) do
    path = Path.join(dir, "#{System.unique_integer([:positive])}")
    files = for {name, bytes} <- files, do: {String.to_charlist(name), bytes}
    :ok = :erl_tar.create(String.to_charlist(path), files, opts)
    File.read!(path)
  end

  # The applications of the fixture without those of Erlang/OTP.
  defp applications do
    for {"lib/" <> path, bytes} <- files(release()),
        String.starts_with?(path, ["greeter", "counter"]),
        do: {path, bytes}
  end

  test "reads a release as an archive like its folder", %{tmp_dir: dir} do
    File.cp_r!(release(), Path.join(dir, "rel"))
    File.write!(Path.join(dir, "rel/releases/COOKIE"), "cookie")
    files = Map.put(files(Path.join(dir, "rel")), "erts-17/bin/erl", "runtime")
    below = for {path, bytes} <- files, do: {"sample/" <> path, bytes}
    {:ok, folder} = acquire(dir, "rel")

    for {name, bytes} <- [
          {"a.tar.gz", tar(dir, files)},
          {"b.tar", tar(dir, files, [])},
          {"c.tar.gz", tar(dir, below)},
          {"d.zip", zip(files)}
        ] do
      File.write!(Path.join(dir, name), bytes)
      assert {:ok, %{diagnostics: []} = archive} = acquire(dir, name)
      {about, others} = Map.pop!(contents(archive), "delivery.json")
      assert others == contents(folder)

      digest = SdmapSpec.Id.digest(bytes)

      assert JSON.decode!(about) == %{
               "layout" => "otp-release",
               "name" => name,
               "sha256" => digest,
               "size" => byte_size(bytes)
             }

      {from_archive, from_folder} = {map(archive), map(folder)}
      assert rest(from_archive) == rest(from_folder)
      assert artifact(from_archive).name == "sample 0.1.0"

      assert artifact(from_archive).attributes ==
               Map.merge(artifact(from_folder).attributes, %{
                 "sha256" => digest,
                 "size" => byte_size(bytes)
               })
    end
  end

  test "reads an escript and an .ez archive", %{tmp_dir: dir} do
    script = "#! /usr/bin/env escript\n%%! -escript main sample_escript\n"
    main = {"sample_escript.beam", "code"}
    File.write!(Path.join(dir, "sample"), script <> zip([main | applications()]))
    File.write!(Path.join(dir, "sample-0.1.0.ez"), zip(applications()))

    for {path, name, layout} <- [
          {"sample", "sample", "escript"},
          {"sample-0.1.0.ez", "sample-0.1.0", "mix-archive"}
        ] do
      assert {:ok, %{diagnostics: []} = acquisition} = acquire(dir, path)
      files = Map.delete(contents(acquisition), "delivery.json")
      assert files == Map.new(applications(), fn {path, bytes} -> {"lib/" <> path, bytes} end)
      contribution = map(acquisition)
      assert %{name: ^name, attributes: %{"layout" => ^layout}} = artifact(contribution)
      assert Enum.any?(contribution.elements, &(&1.type == "unit" and &1.key == "Greeter"))
    end
  end

  test "reads built applications without a release", %{tmp_dir: dir} do
    built =
      for {path, bytes} <- applications(),
          do: {String.replace(path, ~r/-[^\/]+/, "", global: false), bytes}

    folder(dir, "_build/prod/lib", built)
    File.rm_rf!(Path.join(dir, "_build/prod/lib/greeter/priv"))
    File.ln_s!("../../../../priv", Path.join(dir, "_build/prod/lib/greeter/priv"))
    folder(dir, "_build/prod/lib/greeter/consolidated", [{"Elixir.Size.beam", "code"}])

    assert {:ok, %{diagnostics: [link]} = all} = acquire(dir, "_build/prod")
    assert %{severity: :warning, code: :priv_link} = link
    assert "lib/greeter/consolidated/Elixir.Size.beam" in Map.keys(contents(all))
    assert %{name: "app", attributes: %{"layout" => "otp-applications"}} = artifact(map(all))

    assert {:ok, %{diagnostics: [_]} = one} = acquire(dir, "_build/prod/lib/greeter")
    assert {:ok, %{diagnostics: []} = ebin} = acquire(dir, "_build/prod/lib/greeter/ebin")

    of = fn files, prefix ->
      for {path, _} = file <- files, String.starts_with?(path, prefix), into: %{}, do: file
    end

    assert of.(contents(one), "lib/") == of.(contents(all), "lib/greeter/")
    assert of.(contents(ebin), "lib/") == of.(contents(all), "lib/greeter/ebin/")
    assert artifact(map(ebin)).name == "greeter"
  end

  test "takes the protocols as they run from the only place that has them" do
    files = files(release())
    {beam, code} = Enum.find(files, fn {path, _} -> path =~ "Elixir.Greeter.beam" end)
    # Without its protocol, the module would be read from its application.
    broken = Map.put(files, beam, "broken")

    warned? = fn files ->
      {:ok, c} = Analyzer.analyze(input(files))
      Enum.any?(c.diagnostics, &(&1.code == :unreadable_module))
    end

    name = Path.basename(beam)
    assert warned?.(broken)
    refute warned?.(Map.put(broken, "releases/0.1.0/consolidated/" <> name, code))
    refute warned?.(Map.put(broken, "consolidated/" <> name, code))
    one = Map.put(broken, "lib/greeter/consolidated/" <> name, code)
    refute warned?.(one)
    # Two projects, each with protocols of its own: none of them counts.
    assert warned?.(Map.put(one, "lib/counter/consolidated/" <> name, code))
  end

  test "says what it knows but does not read", %{tmp_dir: dir} do
    package = [{"VERSION", "3"}, {"metadata.config", ""}, {"contents.tar.gz", "x"}]
    elf = <<0x7F, "ELF", 0::800>>

    for {bytes, code, text} <- [
          {tar(dir, package, []), :source_package, "source_code"},
          {elf <> "x/.burrito" <> <<0>>, :packed_release, "Burrito"},
          {"MZ" <> elf <> <<1>> <> "BAKE", :packed_release, "Bakeware"},
          {elf, :not_a_release, "program for one operating system"},
          {"#!/usr/bin/env escript\nmain(_) -> ok.\n", :escript_without_archive, "source code"},
          {"text", :not_a_release, "neither a folder nor"},
          {"", :not_a_release, "neither a folder nor"},
          {zip([{"readme", "x"}]), :not_a_release, "no application"},
          {"PK broken", :unreadable_archive, "not a zip"},
          {binary_part(tar(dir, files(release())), 0, 5000), :unreadable_archive, "truncated"}
        ] do
      File.write!(Path.join(dir, "file"), bytes)
      assert {:error, %{severity: :error} = error} = acquire(dir, "file")
      assert {error.code, error.message =~ text} == {code, true}
    end

    folder(dir, "empty/ebin", [{"a.beam", ""}])
    assert {:error, %{code: :not_a_release}} = acquire(dir, "empty")
  end

  test "leaves out links and paths that lead outside, with a warning", %{tmp_dir: dir} do
    File.ln_s!("/etc/hostname", Path.join(dir, "link"))
    files = for {name, bytes} <- files(release()), do: {String.to_charlist(name), bytes}
    link = {~c"lib/greeter-0.1.0/priv/link", String.to_charlist(Path.join(dir, "link"))}
    path = Path.join(dir, "hostile.tar.gz")

    :ok =
      :erl_tar.create(String.to_charlist(path), [link, {~c"../lib/x/ebin/x.beam", "x"} | files], [
        :compressed
      ])

    assert {:ok, acquisition} = acquire(dir, "hostile.tar.gz")
    refute Enum.any?(acquisition.items, &(&1.key =~ "link" or &1.key =~ ".."))

    assert Enum.map(acquisition.diagnostics, &{&1.code, &1.message}) == [
             archive_entry:
               "1 entries of the archive are left out (link), such as lib/greeter-0.1.0/priv/link",
             archive_entry:
               "1 entries of the archive are left out (unsafe name), such as number 2"
           ]
  end
end
