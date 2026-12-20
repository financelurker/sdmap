// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.shipping;

import java.util.List;
import java.util.Set;

/** A shipment without annotations, mapped by Hibernate's Shipment.hbm.xml. */
public class Shipment {
  private Long id;
  private String reference;
  private Carrier carrier;
  private Set<Parcel> parcels;
  private List<String> notes;
  private String cache;
}
