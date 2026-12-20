// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

module io.sdmap.lib {
  requires java.logging;
  exports io.sdmap.lib;
  exports io.sdmap.lib.spi to io.sdmap.app;
}
