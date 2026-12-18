// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.web.filter;

/** Placeholder with the real name. */
public abstract class OncePerRequestFilter implements jakarta.servlet.Filter {
    @Override
    public final void doFilter(jakarta.servlet.ServletRequest request, jakarta.servlet.ServletResponse response, jakarta.servlet.FilterChain chain) {
    }

    protected boolean shouldNotFilter(jakarta.servlet.http.HttpServletRequest request) {
        return false;
    }

    protected abstract void doFilterInternal(jakarta.servlet.http.HttpServletRequest request,
            jakarta.servlet.http.HttpServletResponse response, jakarta.servlet.FilterChain chain);
}
