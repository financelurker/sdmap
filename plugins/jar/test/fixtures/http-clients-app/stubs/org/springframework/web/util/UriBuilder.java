// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.util;

import java.net.URI;

/** Placeholder with the real name and method names. */
public interface UriBuilder {
    UriBuilder host(String host);

    UriBuilder path(String path);

    UriBuilder queryParam(String name, Object... values);

    URI build(Object... vars);
}
