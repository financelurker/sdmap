# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSpec.ConfigValueTest do
  use ExUnit.Case, async: true

  alias SdmSpec.ConfigValue

  doctest ConfigValue

  test "every secret word makes the last segment secret, in any case" do
    for word <- ConfigValue.secret_words() do
      assert ConfigValue.secret_key?("a.b." <> word)
      assert ConfigValue.secret_key?("a.my-" <> String.upcase(word) <> "-x")
      refute ConfigValue.secret_key?(word <> ".name")
    end
  end
end
