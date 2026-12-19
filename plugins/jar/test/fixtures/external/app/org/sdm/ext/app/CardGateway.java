// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.ext.app;

import org.sdm.ext.api.Gateway;

public class CardGateway implements Gateway {
  @Override
  public String charge(String order) {
    return "card " + order;
  }
}
