// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.core;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;

/** An entity whose repository is in another module. */
@Entity
public class Member {
    @Id private Long id;
    private String name;
}
