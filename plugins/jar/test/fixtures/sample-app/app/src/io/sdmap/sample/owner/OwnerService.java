// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sample.owner;

import java.util.List;
import io.sdmap.greeting.Greeter;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

/** Business logic around owners. */
@Service
public class OwnerService {
    private final OwnerRepository repository;

    @Value("${sample.greeting}")
    private String greeting;

    public OwnerService(OwnerRepository repository) {
        this.repository = repository;
    }

    public String welcome(long id) {
        return repository.findById(id).map(o -> Greeter.greet(greeting, o.name())).orElse("");
    }

    public List<Owner> all() {
        return repository.findAll();
    }

    int archive() {
        return repository.archiveInactive();
    }
}
