// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Service;

/** Sends mail on an executor of its own. */
@Service
public class MailService {
    @Async("mailExecutor")
    public void send(String to) {
    }

    public void sendNow(String to) {
    }
}
