// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.callbacks;

import jakarta.servlet.ServletRequestEvent;
import jakarta.servlet.ServletRequestListener;
import org.springframework.stereotype.Component;

/** Runs before and after each request, outside of the filters. */
@Component
public class RequestLog implements ServletRequestListener {
    @Override
    public void requestInitialized(ServletRequestEvent event) {}

    @Override
    public void requestDestroyed(ServletRequestEvent event) {}
}
