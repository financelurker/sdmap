-- SPDX-FileCopyrightText: 2026 financelurker
-- SPDX-License-Identifier: AGPL-3.0-only
ALTER TABLE shop.orders ADD COLUMN status VARCHAR(16) DEFAULT 'new';
ALTER TABLE shop.orders RENAME COLUMN customer TO customer_name;
ALTER TABLE shop.audit RENAME TO order_audit;
DROP TABLE scratch;
