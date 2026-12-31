// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.cb.web;

import jakarta.servlet.http.HttpServletResponse;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/** Methods that answer with an error, without an exception. */
@RestController
public class AnswersController {
    @GetMapping("/answers/sent")
    public void sent(int id, HttpServletResponse response) {
        if (id < 0) {
            response.sendError(503);
        } else {
            response.setStatus(200);
        }
    }

    @GetMapping("/answers/set")
    public void set(int id, HttpServletResponse response) {
        if (id < 0) {
            response.setStatus(404);
        }
    }

    @GetMapping("/answers/made")
    public ResponseEntity<String> made(int id) {
        if (id < 0) {
            return new ResponseEntity<>("", HttpStatus.NOT_FOUND);
        }
        return new ResponseEntity<>("", HttpStatus.OK);
    }

    @GetMapping("/answers/built")
    public ResponseEntity<String> built(int id) {
        if (id < 0) {
            return ResponseEntity.badRequest().body("");
        }
        if (id == 0) {
            return ResponseEntity.status(HttpStatus.CONFLICT).body("");
        }
        return ResponseEntity.ok("");
    }

    /** The code does not show which status. */
    @GetMapping("/answers/either")
    public ResponseEntity<String> either(int id) {
        HttpStatus status = id < 0 ? HttpStatus.NOT_FOUND : HttpStatus.OK;
        return ResponseEntity.status(status).body("");
    }

    /** No handler: for whoever calls it, what it returns is a value. */
    public ResponseEntity<String> asked() {
        return ResponseEntity.badRequest().body("");
    }
}
