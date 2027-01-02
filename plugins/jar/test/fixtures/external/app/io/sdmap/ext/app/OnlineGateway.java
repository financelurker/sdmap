// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.ext.app;

import io.sdmap.ext.api.RefundGateway;
import io.sdmap.ext.api.Registry;

/** What the library may call of it: all but audit. */
public class OnlineGateway implements RefundGateway {
  @Override
  public String charge(String order) {
    return "online " + order;
  }

  @Override
  public void refund(String order) {
    audit();
  }

  public String getName() {
    audit();
    return "online";
  }

  @Registry.Hook
  public void added() {}

  public void audit() {}
}
