// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in the
// bytecode of the file app; this file is never packaged.
package org.springframework.core.io;

import java.io.File;
import java.io.IOException;
import java.nio.charset.Charset;

public interface Resource extends InputStreamSource {
    File getFile() throws IOException;

    String getContentAsString(Charset charset) throws IOException;
}
