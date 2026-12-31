// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.callbacks;

import jakarta.servlet.http.HttpSessionEvent;
import jakarta.servlet.http.HttpSessionListener;
import org.springframework.stereotype.Component;

/** Runs before a request that makes a session. */
@Component
public class SessionLog implements HttpSessionListener {
    @Override
    public void sessionCreated(HttpSessionEvent event) {}
}
