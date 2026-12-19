// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package com.querydsl.jpa.impl;

public class JPAQueryFactory {
  public <T> JPAQuery<T> selectFrom(T path) {
    return new JPAQuery<>();
  }

  public JPAQueryFactory update(Object path) {
    return this;
  }

  public JPAQueryFactory delete(Object path) {
    return this;
  }

  public long execute() {
    return 0;
  }
}
