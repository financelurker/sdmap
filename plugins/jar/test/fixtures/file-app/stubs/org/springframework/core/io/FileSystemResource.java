// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in the
// bytecode of the file app; this file is never packaged.
package org.springframework.core.io;

import java.io.File;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.Charset;

public class FileSystemResource implements WritableResource {
    public FileSystemResource(String path) {}

    public InputStream getInputStream() {
        throw new UnsupportedOperationException();
    }

    public File getFile() {
        throw new UnsupportedOperationException();
    }

    public String getContentAsString(Charset charset) {
        throw new UnsupportedOperationException();
    }

    public OutputStream getOutputStream() {
        throw new UnsupportedOperationException();
    }
}
