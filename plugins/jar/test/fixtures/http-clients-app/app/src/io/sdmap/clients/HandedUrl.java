// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

/** Uses the address it is given. */
public interface HandedUrl {
  void use(String url);
}
