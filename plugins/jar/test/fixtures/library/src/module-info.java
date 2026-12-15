// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

module org.sdm.lib {
  requires java.logging;
  exports org.sdm.lib;
  exports org.sdm.lib.spi to org.sdm.app;
}
