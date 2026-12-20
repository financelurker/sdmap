// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.shipping;

import java.util.List;

/**
 * A parcel without any annotation: META-INF/orm.xml maps it, its carrier
 * and its labels.
 */
public class Parcel {
  private Long id;
  private String trackingCode;
  private int weight;
  private Carrier carrier;
  private List<String> labels;
  private String scratch;

  public Long getId() {
    return id;
  }

  public String getTrackingCode() {
    return trackingCode;
  }

  public int getWeight() {
    return weight;
  }

  public Carrier getCarrier() {
    return carrier;
  }

  public List<String> getLabels() {
    return labels;
  }

  public String getScratch() {
    return scratch;
  }
}
