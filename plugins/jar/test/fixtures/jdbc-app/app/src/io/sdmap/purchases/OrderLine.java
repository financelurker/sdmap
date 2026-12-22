// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.purchases;

import java.util.Set;
import org.springframework.data.annotation.Id;

public class OrderLine {
    @Id Long id;
    String product;
    Set<LineNote> notes;
}
