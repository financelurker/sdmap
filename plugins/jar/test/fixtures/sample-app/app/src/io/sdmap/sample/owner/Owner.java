// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sample.owner;

/** An owner of pets. */
public record Owner(long id, String name, Status status) {

    /** Whether an owner is active. */
    public enum Status {
        ACTIVE,
        ARCHIVED
    }
}
