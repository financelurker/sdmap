// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.paths;

/** A model of attributes, like Spring's. */
public interface Model {
    Model addAttribute(String name, Object value);
}
