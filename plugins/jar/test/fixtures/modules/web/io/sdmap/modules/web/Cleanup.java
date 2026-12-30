// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.web;

import io.sdmap.modules.core.Member;
import io.sdmap.modules.core.Members;
import io.sdmap.modules.core.Tables;
import java.util.List;
import org.springframework.stereotype.Service;

/** Uses a repository of another module and names a table for it. */
@Service
public class Cleanup {
    private final Members members;
    private final Tables tables;

    public Cleanup(Members members, Tables tables) {
        this.members = members;
        this.tables = tables;
    }

    public void notices() {
        tables.empty("notice");
    }

    public void store(Member member) {
        members.save(member);
    }

    public Object load() {
        return members.findById(1L);
    }

    public Object reference() {
        return members.getReferenceById(1L);
    }

    public void storeAll(List<Member> all) {
        all.forEach(members::save);
    }
}
