// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.web;

import io.sdmap.modules.core.Member;
import java.util.List;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

/** The repository of an entity that another module has. */
public interface MemberRepository extends JpaRepository<Member, Long> {
    List<Member> findByName(String name);

    @Query("select m from Member m where m.name like ?1")
    List<Member> search(String name);

    @Query(value = "select * from member where name is null", nativeQuery = true)
    List<Member> unnamed();
}
