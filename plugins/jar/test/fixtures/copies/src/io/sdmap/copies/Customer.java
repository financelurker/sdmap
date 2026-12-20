// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.copies;

import java.math.BigDecimal;
import java.time.LocalDate;

public class Customer {
  private Long id;
  private String name;
  private LocalDate created;
  public BigDecimal total;
  private int visits;

  public Long getId() { return id; }
  public void setId(Long id) { this.id = id; }
  public String getName() { return name; }
  public void setName(String name) { this.name = name; }
  public LocalDate getCreated() { return created; }
  public int getVisits() { return visits; }
  public void setVisits(int visits) { this.visits = visits; }
  public String getLabel() { return name == null ? "?" : name.trim(); }
}
