# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.StepsTest do
  use ExUnit.Case, async: true

  doctest SdmapSdk.Steps

  test "of steps with the same nodes, the one added later comes later" do
    lower = %{"layer" => "z", "kind" => "mechanics", "nodes" => [1, 2]}
    higher = %{lower | "layer" => "a"}

    assert SdmapSdk.Steps.join([lower], [higher]) == {[lower, higher], []}
    assert SdmapSdk.Steps.join([lower], [lower]) == {[lower], []}
  end
end
