// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.errors;

import java.io.IOException;
import java.util.NoSuchElementException;
import org.springframework.dao.DataAccessException;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.MissingServletRequestParameterException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.client.RestClientException;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;
import org.springframework.web.server.ResponseStatusException;

/** A handler for each error that a method of the errors package may cause, or not. */
@RestControllerAdvice(basePackages = "io.sdmap.mvc.errors")
public class ErrorHandlers {
    @ExceptionHandler(Missing.class)
    public String own(Missing e) {
        return "own";
    }

    @ExceptionHandler(Closed.class)
    public String own2(Closed e) {
        return "own2";
    }

    @ExceptionHandler(IllegalArgumentException.class)
    public String iae(IllegalArgumentException e) {
        return "iae";
    }

    @ExceptionHandler(IllegalStateException.class)
    public String ise(IllegalStateException e) {
        return "ise";
    }

    @ExceptionHandler(NullPointerException.class)
    public String npe(NullPointerException e) {
        return "npe";
    }

    @ExceptionHandler(NoSuchElementException.class)
    public String nse(NoSuchElementException e) {
        return "nse";
    }

    @ExceptionHandler(UnsupportedOperationException.class)
    public String uoe(UnsupportedOperationException e) {
        return "uoe";
    }

    @ExceptionHandler(DataAccessException.class)
    public String data(DataAccessException e) {
        return "data";
    }

    @ExceptionHandler(DuplicateKeyException.class)
    public String dup(DuplicateKeyException e) {
        return "dup";
    }

    @ExceptionHandler(MethodArgumentNotValidException.class)
    public String valid(MethodArgumentNotValidException e) {
        return "valid";
    }

    @ExceptionHandler(MethodArgumentTypeMismatchException.class)
    public String type(MethodArgumentTypeMismatchException e) {
        return "type";
    }

    @ExceptionHandler(MissingServletRequestParameterException.class)
    public String missp(MissingServletRequestParameterException e) {
        return "missp";
    }

    @ExceptionHandler(HttpMessageNotReadableException.class)
    public String body(HttpMessageNotReadableException e) {
        return "body";
    }

    @ExceptionHandler(IOException.class)
    public String io(IOException e) {
        return "io";
    }

    @ExceptionHandler(RestClientException.class)
    public String rest(RestClientException e) {
        return "rest";
    }

    @ExceptionHandler(ResponseStatusException.class)
    public String rse(ResponseStatusException e) {
        return "rse";
    }
}
