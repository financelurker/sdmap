// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.sdm.shop.shipping;

/** An express shipment, in a table of its own (joined-subclass). */
public class ExpressShipment extends Shipment {
  private int priority;
}
