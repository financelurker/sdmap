// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import jakarta.annotation.security.RolesAllowed;
import org.springframework.security.access.annotation.Secured;
import org.springframework.security.access.prepost.PostAuthorize;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.stereotype.Service;

/** Secured for users; one method for admins only, one checked after it returns. */
@Service
@Secured("ROLE_USER")
public class AdminService {
    public String overview() {
        return "";
    }

    @PreAuthorize("hasRole(\u0027ADMIN\u0027)")
    public void purge() {
    }

    @PostAuthorize("returnObject == authentication.name")
    public String owner(long id) {
        return "";
    }

    @RolesAllowed("AUDITOR")
    public String audit() {
        return "";
    }
}
