-- SPDX-FileCopyrightText: 2026 financelurker
-- SPDX-License-Identifier: AGPL-3.0-only
CREATE TABLE customers (id VARCHAR(80) PRIMARY KEY, active BOOLEAN NOT NULL);
CREATE TABLE inventory (item VARCHAR(80) PRIMARY KEY, quantity INT NOT NULL);
CREATE TABLE orders (id BIGSERIAL PRIMARY KEY, body TEXT NOT NULL);
CREATE TABLE audit_log (id BIGSERIAL PRIMARY KEY, request TEXT);
CREATE TABLE shipments (id BIGSERIAL PRIMARY KEY, body TEXT NOT NULL);
