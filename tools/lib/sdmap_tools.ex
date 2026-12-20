# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools do
  @moduledoc """
  Repository checks for the Software Documentation Map monorepo.

  Each check is a pure function over data read from the repository and returns
  its findings sorted, so that the same tree always yields the same report.
  The Mix tasks `sdmap.check.spdx`, `sdmap.check.deps` and `sdmap.check.licenses`
  read the repository and print the findings.
  """
end
