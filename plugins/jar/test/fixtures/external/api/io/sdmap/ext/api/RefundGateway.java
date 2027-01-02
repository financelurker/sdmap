// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.ext.api;

/** Declares one method, and gets the other from the interface above. */
public interface RefundGateway extends Gateway {
  void refund(String order);
}
