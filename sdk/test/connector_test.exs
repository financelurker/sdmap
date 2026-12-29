# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ConnectorTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Connector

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
end
