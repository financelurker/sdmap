// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import jakarta.transaction.Transactional;
import org.springframework.stereotype.Service;

/** A composed annotation and the Jakarta annotation. */
@Service
public class CatalogService {
    @ReadOnlyTx
    public String browse() {
        return "";
    }

    @Transactional(value = Transactional.TxType.MANDATORY, rollbackOn = IllegalArgumentException.class)
    public void restock() {
    }

    public void untouched() {
    }
}
