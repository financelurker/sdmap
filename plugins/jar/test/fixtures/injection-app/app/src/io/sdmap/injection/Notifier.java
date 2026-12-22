// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.injection;

import org.springframework.context.annotation.Primary;
import org.springframework.stereotype.Service;

/** Two beans of one interface, one of them primary, and a class that is no bean. */
public interface Notifier {
    void send();
}

@Service
class MailNotifier implements Notifier {
    @Override
    public void send() {
    }
}

@Service
@Primary
class SmsNotifier implements Notifier {
    @Override
    public void send() {
    }
}

class TestNotifier implements Notifier {
    @Override
    public void send() {
    }
}
