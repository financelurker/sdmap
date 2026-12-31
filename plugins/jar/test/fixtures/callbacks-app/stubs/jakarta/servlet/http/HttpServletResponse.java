// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.servlet.http;

/** Placeholder with the real name. */
public interface HttpServletResponse {
    void sendError(int status);

    void setStatus(int status);
}
