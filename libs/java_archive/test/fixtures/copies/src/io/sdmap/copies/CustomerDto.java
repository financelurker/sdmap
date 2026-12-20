// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.copies;

import java.math.BigDecimal;

public class CustomerDto {
  private Long id;
  private String fullName;
  private String created;
  public BigDecimal total;
  private long visits;

  public Long getId() { return id; }
  public void setId(Long id) { this.id = id; }
  public String getFullName() { return fullName; }
  public void setFullName(String fullName) { this.fullName = fullName; }
  public void setCreated(String created) { this.created = created; }
  public void setVisits(long visits) { this.visits = visits; }
}
