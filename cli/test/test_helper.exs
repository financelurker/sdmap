# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

# Tests tagged :browser drive a real browser; they run only where
# SdmapWebmap.Fuzz.Browser.find/1 finds one (SDMAP_BROWSER or the PATH).
exclude = if match?({:ok, _}, SdmapWebmap.Fuzz.Browser.find()), do: [], else: [:browser]
ExUnit.start(capture_log: true, exclude: exclude)
