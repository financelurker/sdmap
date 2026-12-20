// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/** Every method in one transaction: a link to the class. */
@Service
@Transactional
public class AccountService {
    public void open(String name) {
    }

    public void close(String name) {
    }
}
