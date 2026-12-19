// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package feign;

/** Placeholder with the real name and method. */
@FunctionalInterface
public interface RequestInterceptor {
    void apply(RequestTemplate template);
}
