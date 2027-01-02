# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ConnectorTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Acquisition, Connector, Item, Source}

  @tag :tmp_dir
  test "digest of a file larger than one part, and the reason if it cannot be read", %{
    tmp_dir: dir
  } do
    file = Path.join(dir, "a.bin")
    content = String.duplicate("a", 100_000)
    File.write!(file, content)
    assert Connector.digest(file) == {:ok, SdmapSpec.Id.digest(content)}
    assert Connector.digest(Path.join(dir, "missing")) == {:error, :enoent}
  end

  @tag :tmp_dir
  test "the item of a file has the digest of the file as its revision", %{tmp_dir: dir} do
    file = Path.join(dir, "a.txt")
    File.write!(file, "a")

    assert Connector.file_item(file, "key", "from/a.txt") ==
             {:ok,
              %Item{
                key: "key",
                content: {:file, file},
                origin: "from/a.txt",
                revision: "sha256:" <> SdmapSpec.Id.digest("a")
              }}

    assert Connector.file_item(Path.join(dir, "missing"), "key", "a") == {:error, :enoent}
  end

  @tag :tmp_dir
  test "a regular file is one that no symbolic link leads to", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "real/sub"))
    File.write!(Path.join(dir, "real/sub/a.txt"), "abc")
    File.ln_s!("real", Path.join(dir, "link"))
    File.ln_s!("a.txt", Path.join(dir, "real/sub/b.txt"))

    assert Connector.regular_file(dir, "real/sub/a.txt") == {:ok, 3}
    assert Connector.regular_file(dir, "real/sub/b.txt") == {:error, :symlink}
    assert Connector.regular_file(dir, "link/sub/a.txt") == {:error, :symlink}
    assert Connector.regular_file(dir, "real/sub") == {:error, :not_a_file}
    assert Connector.regular_file(dir, "real/missing") == {:error, :enoent}
  end

  test "the revision covers all items and parts, in any order" do
    [a, b] = for key <- ["a", "b"], do: item(key)
    digest = SdmapSpec.Id.digest("x")
    expected = "sha256:" <> SdmapSpec.Id.digest("#{digest} a\n#{digest} b\n")

    assert Connector.revision([a, b]) == expected
    assert Connector.revision([b, a]) == expected

    acquisition = %Acquisition{items: [b], parts: [%{name: "web", type: "jar", items: [a]}]}

    assert Connector.revision(acquisition) ==
             "sha256:" <> SdmapSpec.Id.digest("#{digest} b\n#{digest} web/a\n")
  end

  test "only a pinned source must have the revision of its configuration" do
    source = %Source{id: "s", type: "t", mode: :pinned, base_dir: "/", revision: "sha256:1"}

    assert Connector.check_revision(source, "sha256:1", "project", %{}) == :ok
    assert Connector.check_revision(%{source | mode: :refreshed}, "x", "project", %{}) == :ok

    assert {:error, diagnostic} =
             Connector.check_revision(source, "sha256:2", "project", %{"source" => "s"})

    assert diagnostic.code == :revision_mismatch
    assert diagnostic.location == %{"source" => "s"}

    assert diagnostic.message ==
             "the project does not match the pinned revision (it is sha256:2)"
  end

  defp item(key) do
    revision = "sha256:" <> SdmapSpec.Id.digest("x")
    %Item{key: key, content: {:binary, "x"}, origin: key, revision: revision}
  end
end
