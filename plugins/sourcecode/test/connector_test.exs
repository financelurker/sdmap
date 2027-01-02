# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSourceCode.ConnectorTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Acquisition, Source}
  alias SdmapSourceCode.Connector

  @moduletag :tmp_dir

  defp source(dir, more \\ []) do
    struct!(
      %Source{
        id: "code",
        type: "source_code",
        mode: :refreshed,
        options: %{"path" => "app"},
        base_dir: dir
      },
      more
    )
  end

  defp write(dir, files) do
    for {path, text} <- files do
      file = Path.join([dir, "app", path])
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, text)
    end
  end

  defp keys(%Acquisition{items: items}), do: Enum.map(items, & &1.key)

  test "delivers the Elixir and Erlang files of the project, sorted", %{tmp_dir: dir} do
    write(dir, %{
      "src/b.erl" => "-module(b).",
      "lib/shop/a.ex" => "defmodule A do end",
      "lib/shop.ex" => "",
      "apps/web/lib/w.ex" => "",
      "mix.exs" => "",
      "mix.lock" => "",
      "src/shop.app.src" => "",
      "config/prod.exs" => "",
      "priv/key.pem" => "",
      "_build/prod/lib/x/lib/x.ex" => "",
      "_build/default/lib/meck/hex_metadata.config" => "",
      "deps/jason/lib/jason.ex" => "",
      "deps/jason/mix.exs" => "",
      "deps/jason/test/app/mix.exs" => "",
      "deps/meck/src/meck.app.src" => "",
      "apps/web/assets/node_modules/y/y.ex" => "",
      ".elixir_ls/z.ex" => ""
    })

    assert {:ok, acquisition} = Connector.acquire(source(dir))

    assert keys(acquisition) == [
             "_build/default/lib/meck/hex_metadata.config",
             "apps/web/lib/w.ex",
             "deps/jason/mix.exs",
             "deps/meck/src/meck.app.src",
             "lib/shop.ex",
             "lib/shop/a.ex",
             "mix.exs",
             "mix.lock",
             "src/b.erl",
             "src/shop.app.src"
           ]

    assert acquisition.diagnostics == []
    erl = Enum.find(acquisition.items, &(&1.key == "src/b.erl"))
    assert erl.origin == "app/src/b.erl"
    digest = :crypto.hash(:sha256, "-module(b).") |> Base.encode16(case: :lower)
    assert erl.revision == "sha256:" <> digest
  end

  test "follows no symbolic link", %{tmp_dir: dir} do
    write(dir, %{"lib/a.ex" => ""})
    File.mkdir_p!(Path.join(dir, "outside"))
    File.write!(Path.join(dir, "outside/o.ex"), "")
    File.ln_s!(Path.join(dir, "outside"), Path.join(dir, "app/lib/linked"))
    File.ln_s!(Path.join(dir, "outside/o.ex"), Path.join(dir, "app/lib/o.ex"))
    # A folder in itself does not run forever.
    File.ln_s!(".", Path.join(dir, "app/lib/loop"))
    File.write!(Path.join(dir, "outside/mix.exs"), "")
    File.mkdir_p!(Path.join(dir, "app/deps"))
    File.ln_s!(Path.join(dir, "outside"), Path.join(dir, "app/deps/linked"))

    assert {:ok, acquisition} = Connector.acquire(source(dir))
    assert keys(acquisition) == ["lib/a.ex"]

    File.ln_s!("app", Path.join(dir, "link"))

    assert {:error, %{code: :not_a_folder}} =
             Connector.acquire(source(dir, options: %{"path" => "link"}))
  end

  test "leaves out a large file with a warning", %{tmp_dir: dir} do
    write(dir, %{
      "a.ex" => String.duplicate(" ", 4 * 1024 * 1024),
      "b.ex" => String.duplicate(" ", 4 * 1024 * 1024 + 1)
    })

    assert {:ok, acquisition} = Connector.acquire(source(dir))
    assert keys(acquisition) == ["a.ex"]
    assert [%{severity: :warning, code: :large_file, message: message}] = acquisition.diagnostics
    assert message == "b.ex is larger than 4 MiB; left out"
  end

  test "reads at most 10,000 files and says so", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "app"))

    for i <- 1..10_002 do
      name = i |> Integer.to_string() |> String.pad_leading(5, "0")
      File.write!(Path.join(dir, "app/f#{name}.ex"), "")
    end

    # What describes the project comes first.
    File.write!(Path.join(dir, "app/mix.lock"), "")

    assert {:ok, acquisition} = Connector.acquire(source(dir))
    assert length(acquisition.items) == 10_000
    assert List.last(acquisition.items).key == "mix.lock"
    assert [%{code: :file_limit, message: message}] = acquisition.diagnostics
    assert message == "f10000.ex and the 2 files after it are beyond the first 10000; left out"
  end

  test "checks the pinned revision", %{tmp_dir: dir} do
    write(dir, %{"a.ex" => "one"})
    {:ok, %{items: items}} = Connector.acquire(source(dir))
    revision = SdmapSdk.Connector.revision(items)
    pinned = source(dir, mode: :pinned, revision: revision)
    assert {:ok, _} = Connector.acquire(pinned)
    write(dir, %{"a.ex" => "two"})
    assert {:error, %{severity: :error}} = Connector.acquire(pinned)
  end

  test "reports a folder that is not there", %{tmp_dir: dir} do
    assert {:error, %{code: :unreadable}} = Connector.acquire(source(dir))
  end

  test "validates its options" do
    assert Connector.validate_options(%{"path" => "."}) == :ok
    assert {:error, _} = Connector.validate_options(%{})
    assert {:error, _} = Connector.validate_options(%{"path" => "../other"})
  end

  test "finds a project with a release, which it does not follow links to", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "mix.exs"), "")
    assert Connector.detect(dir) == :none
    File.mkdir_p!(Path.join(dir, "_build/dev/lib"))
    assert Connector.detect(dir) == :none
    File.ln_s!("lib", Path.join(dir, "_build/dev/rel"))
    assert Connector.detect(dir) == :none
    File.mkdir_p!(Path.join(dir, "_build/prod/rel/shop"))

    assert Connector.detect(dir) ==
             {:ok, %{name: Path.basename(dir), options: %{"path" => "."}}}

    File.rm!(Path.join(dir, "mix.exs"))
    assert Connector.detect(dir) == :none
    File.write!(Path.join(dir, "rebar.config"), "")
    assert {:ok, _} = Connector.detect(dir)
  end

  describe "a package of Hex" do
    defp tar(dir, files, opts) do
      path = Path.join(dir, "#{System.unique_integer([:positive])}")
      files = for {name, bytes} <- files, do: {String.to_charlist(name), bytes}
      :ok = :erl_tar.create(String.to_charlist(path), files, opts)
      File.read!(path)
    end

    test "delivers the files that the folder of the library has", %{tmp_dir: dir} do
      files = %{
        "lib/shop.ex" => "defmodule Shop do end",
        "src/shop.app.src" => "{}.",
        "mix.exs" => "mix",
        "deps/x/lib/x.ex" => "",
        "priv/a.txt" => "",
        "lib/large.ex" => String.duplicate(" ", 4 * 1024 * 1024 + 1)
      }

      write(dir, Map.put(files, "hex_metadata.config", "meta"))

      package = [
        {"VERSION", "3"},
        {"metadata.config", "meta"},
        {"contents.tar.gz", tar(dir, files, [:compressed])}
      ]

      File.write!(Path.join(dir, "shop-1.0.0.tar"), tar(dir, package, []))

      assert {:ok, folder} = Connector.acquire(source(dir))

      assert {:ok, read} =
               Connector.acquire(source(dir, options: %{"path" => "shop-1.0.0.tar"}))

      assert keys(read) == ["hex_metadata.config", "lib/shop.ex", "mix.exs", "src/shop.app.src"]
      assert Enum.map(read.items, & &1.revision) == Enum.map(folder.items, & &1.revision)
      assert [%{code: :large_file}] = read.diagnostics
      assert [%{content: {:binary, "meta"}, origin: "shop-1.0.0.tar"} | _] = read.items
    end

    test "is refused if it is broken, and its unsafe entries are left out", %{tmp_dir: dir} do
      read = fn bytes ->
        File.write!(Path.join(dir, "p.tar"), bytes)
        Connector.acquire(source(dir, options: %{"path" => "p.tar"}))
      end

      assert {:error, %{code: :not_a_package}} = read.("text")
      assert {:error, %{code: :not_a_package}} = read.(tar(dir, [{"mix.exs", ""}], []))
      assert {:error, %{code: :not_a_package}} = read.(tar(dir, [{"contents.tar.gz", "x"}], []))

      contents = tar(dir, [{"../a.ex", ""}, {"b.ex", ""}], [:compressed])

      assert {:ok, %{diagnostics: [warning]} = acquisition} =
               read.(tar(dir, [{"contents.tar.gz", contents}], []))

      assert keys(acquisition) == ["b.ex"]
      assert %{code: :archive_entry} = warning
    end
  end
end
