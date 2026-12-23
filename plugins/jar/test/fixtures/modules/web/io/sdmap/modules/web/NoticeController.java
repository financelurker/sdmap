// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.web;

import io.sdmap.modules.core.Base;
import io.sdmap.modules.core.Notice;
import io.sdmap.modules.core.Notices;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;

/** Calls the core module in every way a call can name it. */
@RestController
public class NoticeController extends Base {
    @Autowired private Notices notices;

    @PostMapping("/notices")
    public String show(String id) {
        Notice notice = notices.find(id);
        String title = notice.getTitle();
        return page(stamp(title));
    }
}
