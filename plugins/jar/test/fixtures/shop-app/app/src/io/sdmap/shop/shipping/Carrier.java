// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.shipping;

import jakarta.persistence.Column;
import jakarta.persistence.ElementCollection;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.MapKeyColumn;
import jakarta.persistence.OrderColumn;
import jakarta.persistence.SecondaryTable;
import jakarta.persistence.Transient;
import java.util.List;
import java.util.Map;
import org.hibernate.annotations.Formula;

/**
 * A carrier with property access (its id is on a getter): its state is in
 * its properties, a part of it in a secondary table, one property is
 * computed by SQL.
 */
@Entity
@SecondaryTable(name = "carrier_contract")
public class Carrier {
  private Long key;
  private String label;
  private String terms;
  private int parcels;
  private List<String> hubs;
  private Map<String, String> rates;
  private String cache;

  @Id
  public Long getId() {
    return key;
  }

  public void setId(Long id) {
    this.key = id;
  }

  @Column(name = "carrier_name")
  public String getName() {
    return label;
  }

  @Column(table = "carrier_contract")
  public String getTerms() {
    return terms;
  }

  @Formula("(select count(*) from shipment s where s.carrier_id = id)")
  public int getParcels() {
    return parcels;
  }

  @ElementCollection
  @OrderColumn
  public List<String> getHubs() {
    return hubs;
  }

  @ElementCollection
  @MapKeyColumn(name = "zone")
  public Map<String, String> getRates() {
    return rates;
  }

  @Transient
  public String getCache() {
    return cache;
  }
}
