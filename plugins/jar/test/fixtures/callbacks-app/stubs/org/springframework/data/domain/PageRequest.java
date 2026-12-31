// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.domain;

/** Placeholder with the real name and method names. */
public class PageRequest implements Pageable {
    public static PageRequest of(int number, int size, Sort sort) {
        return new PageRequest();
    }
}
