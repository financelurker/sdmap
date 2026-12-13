# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmTools do
  @moduledoc """
  Repository checks for the Software Documentation Map monorepo.

  Each check is a pure function over data read from the repository and returns
  its findings sorted, so that the same tree always yields the same report.
  The Mix tasks `sdm.check.spdx`, `sdm.check.deps` and `sdm.check.licenses`
  read the repository and print the findings.
  """
end
