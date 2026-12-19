// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.boot.web.client;

import org.springframework.web.client.RestTemplate;

/** Placeholder with the real name and method names. */
@FunctionalInterface
public interface RestTemplateCustomizer {
    void customize(RestTemplate restTemplate);
}
