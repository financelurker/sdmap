// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.ext.app;

import io.sdmap.ext.api.Gateway;

public class CardGateway implements Gateway {
  @Override
  public String charge(String order) {
    return "card " + order;
  }
}
