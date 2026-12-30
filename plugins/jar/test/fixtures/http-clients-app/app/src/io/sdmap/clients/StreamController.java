// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.stereotype.Controller;
import org.springframework.web.bind.annotation.GetMapping;

/** Serves what the application asks itself for, and a JSP. */
@Controller
public class StreamController {
    @GetMapping("/stream")
    public String stream() {
        return "stream";
    }

    @GetMapping("/page")
    public String page() {
        return "forward:/WEB-INF/page.jsp";
    }
}
