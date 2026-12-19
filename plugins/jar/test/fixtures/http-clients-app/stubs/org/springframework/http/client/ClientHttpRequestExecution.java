// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.http.client;

import org.springframework.http.HttpRequest;

/** Placeholder with the real name and method. */
public interface ClientHttpRequestExecution {
    ClientHttpResponse execute(HttpRequest request, byte[] body);
}
