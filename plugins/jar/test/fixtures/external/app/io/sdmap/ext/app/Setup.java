// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.ext.app;

import io.sdmap.ext.api.Registry;

/** Hands an object of the app to the library. */
public class Setup {
  public void start() {
    Registry.add(new OnlineGateway());
  }
}
