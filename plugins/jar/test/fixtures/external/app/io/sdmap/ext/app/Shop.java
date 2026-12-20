// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.ext.app;

import io.sdmap.ext.api.Gateway;

/** Calls the library interface itself: the call names Gateway. */
public class Shop {
  private final Gateway gateway;

  public Shop(Gateway gateway) {
    this.gateway = gateway;
  }

  public String buy(String order) {
    return gateway.charge(order);
  }
}
