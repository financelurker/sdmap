# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.ConnectorTest do
  use ExUnit.Case, async: true

  alias SdmapBeamAnalyzer.Connector
  alias SdmapSdk.{Item, Source}

  @moduletag :tmp_dir

  defp source(dir, mode \\ :refreshed, revision \\ nil),
    do: %Source{
      id: "app",
      type: "otp_release",
      mode: mode,
      base_dir: dir,
      revision: revision,
      options: %{"path" => "rel"}
    }

  setup %{tmp_dir: dir} do
    File.cp_r!(SdmapBeamAnalyzer.TestHelper.release(), Path.join(dir, "rel"))
    File.mkdir_p!(Path.join(dir, "rel/erts-17.1.3/bin"))
    File.write!(Path.join(dir, "rel/erts-17.1.3/bin/beam.smp"), "runtime")
    File.mkdir_p!(Path.join(dir, "rel/lib/greeter-0.1.0/priv/schemas/v1"))
    File.write!(Path.join(dir, "rel/lib/greeter-0.1.0/priv/data.txt"), "data")
    File.write!(Path.join(dir, "rel/lib/greeter-0.1.0/priv/schemas/v1/greeting.json"), "{}")
    File.ln_s!("/etc/hostname", Path.join(dir, "rel/lib/greeter-0.1.0/priv/link.json"))
    File.mkdir_p!(Path.join(dir, "rel/lib/kernel-11.0.5/priv/lib"))
    File.write!(Path.join(dir, "rel/lib/kernel-11.0.5/priv/lib/native.so"), "native")
    :ok
  end

  test "delivers the release files and the files of priv/, the runtime left out", %{
    tmp_dir: dir
  } do
    assert {:ok, items} = Connector.acquire(source(dir))
    keys = Enum.map(items, & &1.key)
    assert keys == Enum.sort(keys)
    assert "releases/start_erl.data" in keys
    assert "releases/0.1.0/sample.rel" in keys
    assert "lib/greeter-0.1.0/ebin/greeter.app" in keys
    assert "lib/counter-0.2.0/ebin/counter_server.beam" in keys
    refute Enum.any?(keys, &String.contains?(&1, "erts-"))

    # Not the symbolic link, nor the files of an application of Erlang/OTP.
    assert for(k <- keys, String.contains?(k, "/priv/"), do: k) == [
             "lib/greeter-0.1.0/priv/banner.txt",
             "lib/greeter-0.1.0/priv/data.txt",
             "lib/greeter-0.1.0/priv/schemas/greeting.schema.json",
             "lib/greeter-0.1.0/priv/schemas/v1/greeting.json"
           ]

    item = Enum.find(items, &(&1.key == "releases/start_erl.data"))

    assert %Item{
             origin: "rel/releases/start_erl.data",
             content: {:file, file},
             revision: "sha256:" <> digest
           } = item

    assert digest == SdmapSpec.Id.digest(File.read!(file))
  end

  test "never opens the cookie", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "rel/releases/COOKIE"), "secret")

    assert {:ok, items} = Connector.acquire(source(dir))
    item = Enum.find(items, &(&1.key == "releases/COOKIE"))
    assert item.content == {:binary, ""}
    assert item.revision == "sha256:" <> SdmapSpec.Id.digest("")
  end

  test "delivers the consolidated protocols of each release version", %{tmp_dir: dir} do
    folder = Path.join(dir, "rel/releases/0.1.0/consolidated")
    File.mkdir_p!(folder)
    File.write!(Path.join(folder, "Elixir.Size.beam"), "code")
    File.write!(Path.join(folder, "notes.txt"), "")

    assert {:ok, items} = Connector.acquire(source(dir))

    assert for(%{key: "releases/0.1.0/consolidated/" <> name} <- items, do: name) ==
             ["Elixir.Size.beam"]
  end

  test "leaves out a file of priv/ that is too large, with a warning", %{tmp_dir: dir} do
    # A sparse file: larger than the limit, without writing its bytes.
    {:ok, file} = :file.open(Path.join(dir, "rel/lib/greeter-0.1.0/priv/large.bin"), [:write])
    {:ok, _} = :file.position(file, 64 * 1024 * 1024 + 1)
    :ok = :file.write(file, "x")
    :ok = :file.close(file)

    assert {:ok, %SdmapSdk.Acquisition{items: items, diagnostics: [warning]}} =
             Connector.acquire(source(dir))

    assert "lib/greeter-0.1.0/priv/data.txt" in Enum.map(items, & &1.key)
    refute "lib/greeter-0.1.0/priv/large.bin" in Enum.map(items, & &1.key)
    assert %{severity: :warning, code: :large_file} = warning
    assert warning.message =~ "lib/greeter-0.1.0/priv/large.bin is larger than 64 MiB"
  end

  test "checks the pinned revision", %{tmp_dir: dir} do
    {:ok, items} = Connector.acquire(source(dir))
    revision = SdmapSdk.Connector.revision(items)

    assert {:ok, _} = Connector.acquire(source(dir, :pinned, revision))

    assert {:error, %{code: :revision_mismatch}} =
             Connector.acquire(source(dir, :pinned, "sha256:00"))
  end

  test "refuses symbolic links, a missing lib folder and a path that is not a folder", %{
    tmp_dir: dir
  } do
    beam = Path.join(dir, "rel/lib/counter-0.2.0/ebin/counter_server.beam")
    File.rm!(beam)
    File.ln_s!("/etc/hostname", beam)
    assert {:error, %{code: :symlink}} = Connector.acquire(source(dir))

    File.rm_rf!(Path.join(dir, "rel/lib"))
    assert {:error, %{code: :not_found}} = Connector.acquire(source(dir))

    File.write!(Path.join(dir, "file"), "x")

    assert {:error, %{code: :not_a_release}} =
             Connector.acquire(%{source(dir) | options: %{"path" => "file"}})
  end

  test "validates its options" do
    assert Connector.validate_options(%{"path" => "rel"}) == :ok
    assert Connector.validate_options(%{}) == {:error, [{"", "is missing the member path"}]}

    assert Connector.validate_options(%{"path" => "../rel"}) ==
             {:error, [{"/path", "must be a relative path without .. segments"}]}

    assert Connector.validate_options(%{"path" => "rel", "x" => 1}) ==
             {:error, [{"/x", "is not an option of the otp_release connector"}]}
  end

  describe "detect/1" do
    defp build(dir, env, name) do
      release = Path.join([dir, "_build", env, "rel", name])
      File.mkdir_p!(Path.join(release, "releases"))
      File.write!(Path.join(release, "releases/start_erl.data"), "17.1.3 0.1.0")
    end

    test "finds the release built in the folder, of prod first", %{tmp_dir: dir} do
      assert Connector.detect(dir) == :none

      build(dir, "dev", "greeter")

      assert Connector.detect(dir) ==
               {:ok, %{name: "greeter", options: %{"path" => "_build/dev/rel/greeter"}}}

      build(dir, "prod", "shop")

      assert Connector.detect(dir) ==
               {:ok, %{name: "shop", options: %{"path" => "_build/prod/rel/shop"}}}
    end

    test "follows no symbolic links", %{tmp_dir: dir} do
      build(Path.join(dir, "elsewhere"), "prod", "shop")
      File.ln_s!(Path.join(dir, "elsewhere/_build"), Path.join(dir, "_build"))
      assert Connector.detect(dir) == :none
    end
  end
end
