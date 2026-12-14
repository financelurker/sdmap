-- SPDX-FileCopyrightText: 2026 financelurker
-- SPDX-License-Identifier: AGPL-3.0-only
CREATE SCHEMA IF NOT EXISTS shop;

CREATE TABLE shop.orders (
  id BIGSERIAL PRIMARY KEY,
  customer VARCHAR(80) NOT NULL,
  total NUMERIC(10, 2)
);

CREATE TABLE shop.audit (
  id BIGINT NOT NULL,
  note TEXT
);

CREATE TABLE scratch (x INT);
