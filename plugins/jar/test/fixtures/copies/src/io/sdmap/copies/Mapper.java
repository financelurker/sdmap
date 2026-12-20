// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.copies;

public class Mapper {
  public CustomerDto toDto(Customer c) {
    CustomerDto dto = new CustomerDto();
    dto.setId(c.getId());
    dto.setFullName(c.getName());
    dto.setCreated(String.valueOf(c.getCreated()));
    dto.total = c.total;
    dto.setVisits(c.getVisits());
    return dto;
  }

  public void viaVariable(Customer c, CustomerDto dto) {
    String n = c.getName();
    dto.setFullName(n);
  }

  public void conditional(Customer c, CustomerDto dto) {
    if (c.getName() != null) {
      dto.setFullName(c.getName());
    }
  }

  public CustomerView toView(Customer c) {
    return new CustomerView(c.getId(), c.getName());
  }

  public void notCopies(Customer c, CustomerDto dto) {
    dto.setFullName(c.getName() + "!");
    dto.setFullName(join(c.getName(), 1));
    dto.setFullName("fixed");
  }

  private static String join(String a, int b) { return a + b; }
}
