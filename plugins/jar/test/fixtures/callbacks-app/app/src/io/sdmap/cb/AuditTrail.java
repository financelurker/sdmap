// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

/** A default entity listener of orm.xml: no annotation, its callback is named there. */
public class AuditTrail {
    void stamp(Object entity) {}
}
