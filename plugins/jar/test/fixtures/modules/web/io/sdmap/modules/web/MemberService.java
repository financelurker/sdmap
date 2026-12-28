// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.web;

import io.sdmap.modules.core.Member;
import jakarta.persistence.EntityManager;
import org.springframework.stereotype.Service;

/** Stores an entity of another module. */
@Service
public class MemberService {
    private final EntityManager entities;
    private final MemberRepository members;

    public MemberService(EntityManager entities, MemberRepository members) {
        this.entities = entities;
        this.members = members;
    }

    public void join(Member member) {
        entities.persist(member);
    }

    public void rename(Member member) {
        members.save(member);
    }
}
