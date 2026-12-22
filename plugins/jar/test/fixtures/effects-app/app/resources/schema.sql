-- SPDX-FileCopyrightText: 2026 financelurker
-- SPDX-License-Identifier: AGPL-3.0-only

CREATE TABLE orders (item VARCHAR(64), n INT);
CREATE TABLE reservations (item VARCHAR(64), n INT);
CREATE TABLE prices (item VARCHAR(64), n INT);
CREATE TABLE invoices (item VARCHAR(64), n INT);
CREATE TABLE bookings (item VARCHAR(64), n INT);
CREATE TABLE home_tax (item VARCHAR(64), n INT);
CREATE TABLE export_tax (item VARCHAR(64), n INT);
CREATE TABLE stock (item VARCHAR(64), n INT);
CREATE TABLE counts (item VARCHAR(64), n INT);
CREATE TABLE restocks (item VARCHAR(64), n INT);
CREATE TABLE drafts (item VARCHAR(64), n INT);
CREATE TABLE failures (item VARCHAR(64), n INT);
CREATE TABLE audit (item VARCHAR(64), n INT);
CREATE TABLE shipments (item VARCHAR(64), n INT);
CREATE TABLE outbox (item VARCHAR(64), n INT);
CREATE TABLE labels (item VARCHAR(64), n INT);
CREATE TABLE notifications (item VARCHAR(64), n INT);
CREATE TABLE mails (item VARCHAR(64), n INT);
CREATE TABLE return_log (item VARCHAR(64), n INT);
CREATE TABLE refunds (item VARCHAR(64), n INT);
