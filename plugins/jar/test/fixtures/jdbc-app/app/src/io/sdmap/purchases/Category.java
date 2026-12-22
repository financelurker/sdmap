// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.purchases;

import java.util.Set;
import org.springframework.data.annotation.Id;

/** Contains itself, and has no annotation that tells its store. */
public class Category {
    @Id Long id;
    Set<Category> children;
}
