# Third-Party Licenses & Acknowledgements

LabelPlus is licensed under the **Mozilla Public License Version 2.0 (MPL-2.0)** (see [`LICENSE`](LICENSE)).

When LabelPlus is distributed in compiled binary form (such as `LabelPlus.app`, `.dmg`, or dynamic/static engine libraries), the runtime dependencies listed below and portions of the Rust standard library are linked into the resulting binaries.

> **Maintenance note:** When updating `engine/Cargo.toml` or `engine/Cargo.lock`, update this file accordingly (and keep `macos/Sources/LabelPlusApp/Resources/Legal/THIRD_PARTY_LICENSES.md` synchronized).

---

## Project Inspiration & Acknowledgements

LabelPlus builds upon the conventions, workflow, and ecosystem pioneered by the comic scanlation & translation community:

| Project | Role / Relationship | Link |
| --- | --- | --- |
| **LabelPlus** (by Noodlefighter) | Original manga translation & labeling specification and `.txt` format inspiration | https://noodlefighter.com/label_plus/ |
| **LabelPlusFX** (by Meodinger Wang) | Cross-platform workflow and feature design inspiration | https://github.com/Meodinger/LabelPlusFX |
| **LabelPlusFX_New** (by Lost-Swords) | Community-maintained fork and feature reference | https://github.com/Lost-Swords/LabelPlusFX_New |
| **labelplus-sdk** (by SHaRin) | Core cross-platform LabelPlus document/proofread SDK linked into `labelplus-engine` | https://github.com/syriku/labelplus-sdk |
| **繁化姬 (Fanhuaji / zhconvert.org)** | Optional user-selected online Simplified/Traditional Chinese conversion API | https://zhconvert.org |

---

## Direct Rust Engine Dependencies

| Package | Version | License (SPDX) | Repository | Copyright / Attribution |
| --- | --- | --- | --- | --- |
| `labelplus-sdk` | `0.1.0` | `BSD-2-Clause` | https://github.com/syriku/labelplus-sdk | Copyright (c) 2026, SHaRin |
| `uniffi` | `0.29.5` | `MPL-2.0` | https://github.com/mozilla/uniffi-rs | Copyright (c) Mozilla Corporation and UniFFI contributors |
| `indexmap` | `2.14.2` | `Apache-2.0 OR MIT` | https://github.com/indexmap-rs/indexmap | bluss, Josh Stone, and contributors |
| `regex` | `1.13.2` | `MIT OR Apache-2.0` | https://github.com/rust-lang/regex | Copyright (c) 2014 The Rust Project Developers |
| `serde` | `1.0.229` | `MIT OR Apache-2.0` | https://github.com/serde-rs/serde | Erick Tryzelaar, David Tolnay |
| `serde_json` | `1.0.154` | `MIT OR Apache-2.0` | https://github.com/serde-rs/json | Serde contributors (Erick Tryzelaar, David Tolnay) |
| `thiserror` | `2.0.21` | `MIT OR Apache-2.0` | https://github.com/dtolnay/thiserror | David Tolnay |
| `unicode-segmentation` | `1.14.0` | `MIT OR Apache-2.0` | https://github.com/unicode-rs/unicode-segmentation | Copyright (c) 2012-2015 The Rust Project Developers |
| `windows-core` | `0.100.0` | `MIT OR Apache-2.0` | https://github.com/microsoft/windows-rs | Copyright (c) Microsoft Corporation |

---

## Transitive Runtime Dependencies (Linked into Compiled Artifacts)

| Package | Version | License (SPDX) | Repository |
| --- | --- | --- | --- |
| `aho-corasick` | `1.1.5` | `Unlicense OR MIT` | https://github.com/BurntSushi/aho-corasick |
| `anyhow` | `1.0.105` | `MIT OR Apache-2.0` | https://github.com/dtolnay/anyhow |
| `bitflags` | `2.13.2` | `MIT OR Apache-2.0` | https://github.com/bitflags/bitflags |
| `bytes` | `1.12.2` | `MIT` | https://github.com/tokio-rs/bytes |
| `camino` | `1.2.6` | `MIT OR Apache-2.0` | https://github.com/camino-rs/camino |
| `cargo-platform` | `0.1.9` | `MIT OR Apache-2.0` | https://github.com/rust-lang/cargo |
| `cargo_metadata` | `0.19.2` | `MIT` | https://github.com/oli-obk/cargo_metadata |
| `cfg-if` | `1.0.5` | `MIT OR Apache-2.0` | https://github.com/rust-lang/cfg-if |
| `equivalent` | `1.0.3` | `Apache-2.0 OR MIT` | https://github.com/indexmap-rs/equivalent |
| `errno` | `0.3.15` | `MIT OR Apache-2.0` | https://github.com/lambda-fairy/rust-errno |
| `fastrand` | `2.5.0` | `Apache-2.0 OR MIT` | https://github.com/smol-rs/fastrand |
| `fs-err` | `2.11.0` | `MIT/Apache-2.0` | https://github.com/andrewhickman/fs-err |
| `getrandom` | `0.3.4`, `0.4.3` | `MIT OR Apache-2.0` | https://github.com/rust-random/getrandom |
| `hashbrown` | `0.17.2` | `MIT OR Apache-2.0` | https://github.com/rust-lang/hashbrown |
| `heck` | `0.5.0` | `MIT OR Apache-2.0` | https://github.com/withoutboats/heck |
| `itoa` | `1.0.19` | `MIT OR Apache-2.0` | https://github.com/dtolnay/itoa |
| `libc` | `0.2.191` | `MIT OR Apache-2.0` | https://github.com/rust-lang/libc |
| `memchr` | `2.8.3` | `Unlicense OR MIT` | https://github.com/BurntSushi/memchr |
| `once_cell` | `1.21.4` | `MIT OR Apache-2.0` | https://github.com/matklad/once_cell |
| `regex-automata` | `0.4.19` | `MIT OR Apache-2.0` | https://github.com/rust-lang/regex |
| `regex-syntax` | `0.8.12` | `MIT OR Apache-2.0` | https://github.com/rust-lang/regex |
| `rustix` | `1.1.6` | `Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT` | https://github.com/bytecodealliance/rustix |
| `semver` | `1.0.28` | `MIT OR Apache-2.0` | https://github.com/dtolnay/semver |
| `serde_core` | `1.0.229` | `MIT OR Apache-2.0` | https://github.com/serde-rs/serde |
| `siphasher` | `0.3.11` | `MIT/Apache-2.0` | https://github.com/jedisct1/rust-siphash |
| `static_assertions` | `1.1.0` | `MIT OR Apache-2.0` | https://github.com/nvzqz/static-assertions-rs |
| `tempfile` | `3.27.0` | `MIT OR Apache-2.0` | https://github.com/Stebalien/tempfile |
| `toml` | `0.5.11` | `MIT/Apache-2.0` | https://github.com/toml-rs/toml |
| `uniffi_core` | `0.29.5` | `MPL-2.0` | https://github.com/mozilla/uniffi-rs |
| `uniffi_meta` | `0.29.5` | `MPL-2.0` | https://github.com/mozilla/uniffi-rs |
| `uniffi_pipeline` | `0.29.5` | `MPL-2.0` | https://github.com/mozilla/uniffi-rs |
| `windows-link` | `0.100.0` | `MIT OR Apache-2.0` | https://github.com/microsoft/windows-rs |
| `windows-result` | `0.100.0` | `MIT OR Apache-2.0` | https://github.com/microsoft/windows-rs |
| `windows-strings` | `0.100.0` | `MIT OR Apache-2.0` | https://github.com/microsoft/windows-rs |
| `zmij` | `1.0.23` | `MIT` | https://github.com/dtolnay/zmij |

## Build-Time & Code-Generation Dependencies

The following procedural macro and code-generation crates are used at build time (including `uniffi-bindgen`) and are not linked into runtime binaries:

- `proc-macro2`, `quote`, `syn`, `serde_derive`, `thiserror-impl`, `windows-implement`, `windows-interface` (`MIT OR Apache-2.0`)
- `unicode-ident` (`(MIT OR Apache-2.0) AND Unicode-3.0`)
- `uniffi_macros`, `uniffi_internal_macros`, `uniffi_bindgen`, `uniffi_udl` (`MPL-2.0`)
- `askama`, `askama_derive`, `askama_parser`, `basic-toml`, `clap`, `glob`, `goblin`, `log`, `minimal-lexical`, `nom`, `percent-encoding`, `plain`, `scroll`, `smawk`, `textwrap`, `unicode-width`, `weedle2`, `winnow` (`MIT` or `MIT OR Apache-2.0`)

## Toolchain Runtime

| Component | License (SPDX) | Repository | Copyright / Attribution |
| --- | --- | --- | --- |
| Rust Standard Library (`core`, `alloc`, `std`) | `MIT OR Apache-2.0` | https://github.com/rust-lang/rust | Copyright (c) The Rust Project Developers |

---

## License Texts and Copyright Notices

### 1. BSD 2-Clause License (`labelplus-sdk`)

```text
BSD 2-Clause License

Copyright (c) 2026, SHaRin

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### 2. Mozilla Public License Version 2.0 (`uniffi-rs`)

Applies to `uniffi`, `uniffi_core`, `uniffi_meta`, `uniffi_pipeline`, `uniffi_macros`, `uniffi_internal_macros`, `uniffi_bindgen`, and `uniffi_udl`.

Source code for `uniffi-rs` is available at https://github.com/mozilla/uniffi-rs under the Mozilla Public License Version 2.0. The complete verbatim text of MPL-2.0 is provided in [`LICENSE`](LICENSE) (and bundled in the application as `LICENSE.txt`).

### 3. MIT License

Applies to `aho-corasick`, `anyhow`, `bitflags`, `bytes`, `camino`, `cargo-platform`, `cargo_metadata`, `cfg-if`, `equivalent`, `errno`, `fastrand`, `fs-err`, `getrandom`, `hashbrown`, `heck`, `indexmap`, `itoa`, `libc`, `memchr`, `once_cell`, `proc-macro2`, `quote`, `regex`, `regex-automata`, `regex-syntax`, `rustix`, `semver`, `serde`, `serde_core`, `serde_derive`, `serde_json`, `siphasher`, `static_assertions`, `syn`, `tempfile`, `thiserror`, `thiserror-impl`, `toml`, `unicode-ident`, `unicode-segmentation`, `windows-core`, `windows-implement`, `windows-interface`, `windows-link`, `windows-result`, `windows-strings`, `zmij`, and the Rust Standard Library.

Notable upstream copyright notices:

- `aho-corasick`, `memchr`: `Copyright (c) 2015 Andrew Gallant`
- `bytes`: `Copyright (c) 2018 Carl Lerche`
- `cargo_metadata`: `Copyright (c) 2016 Oliver Schneider`
- `indexmap`: `Copyright (c) 2016-2017 bluss and Josh Stone`
- `regex`, `regex-automata`, `regex-syntax`, `libc`, `unicode-segmentation`, Rust Standard Library: `Copyright (c) The Rust Project Developers`
- `rustix`: `Copyright (c) 2019-2024 Dan Gohman and contributors`
- `tempfile`: `Copyright (c) 2015 Steven Allen`
- `windows-core`, `windows-implement`, `windows-interface`, `windows-link`, `windows-result`, `windows-strings`: `Copyright (c) Microsoft Corporation`

```text
Permission is hereby granted, free of charge, to any
person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the
Software without restriction, including without
limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software
is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice
shall be included in all copies or substantial portions
of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF
ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED
TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT
SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR
IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.
```

### 4. Apache License, Version 2.0

Applies to dual-licensed (`MIT OR Apache-2.0` / `Apache-2.0 OR MIT`) crates listed above and the Rust Standard Library.

```text
                              Apache License
                        Version 2.0, January 2004
                     http://www.apache.org/licenses/

TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

1. Definitions.

   "License" shall mean the terms and conditions for use, reproduction,
   and distribution as defined by Sections 1 through 9 of this document.

   "Licensor" shall mean the copyright owner or entity authorized by
   the copyright owner that is granting the License.

   "Legal Entity" shall mean the union of the acting entity and all
   other entities that control, are controlled by, or are under common
   control with that entity. For the purposes of this definition,
   "control" means (i) the power, direct or indirect, to cause the
   direction or management of such entity, whether by contract or
   otherwise, or (ii) ownership of fifty percent (50%) or more of the
   outstanding shares, or (iii) beneficial ownership of such entity.

   "You" (or "Your") shall mean an individual or Legal Entity
   exercising permissions granted by this License.

   "Source" form shall mean the preferred form for making modifications,
   including but not limited to software source code, documentation
   source, and configuration files.

   "Object" form shall mean any form resulting from mechanical
   transformation or translation of a Source form, including but
   not limited to compiled object code, generated documentation,
   and conversions to other media types.

   "Work" shall mean the work of authorship, whether in Source or
   Object form, made available under the License, as indicated by a
   copyright notice that is included in or attached to the work
   (an example is provided in the Appendix below).

   "Derivative Works" shall mean any work, whether in Source or Object
   form, that is based on (or derived from) the Work and for which the
   editorial revisions, annotations, elaborations, or other modifications
   represent, as a whole, an original work of authorship. For the purposes
   of this License, Derivative Works shall not include works that remain
   separable from, or merely link (or bind by name) to the interfaces of,
   the Work and Derivative Works thereof.

   "Contribution" shall mean any work of authorship, including
   the original version of the Work and any modifications or additions
   to that Work or Derivative Works thereof, that is intentionally
   submitted to Licensor for inclusion in the Work by the copyright owner
   or by an individual or Legal Entity authorized to submit on behalf of
   the copyright owner. For the purposes of this definition, "submitted"
   means any form of electronic, verbal, or written communication sent
   to the Licensor or its representatives, including but not limited to
   communication on electronic mailing lists, source code control systems,
   and issue tracking systems that are managed by, or on behalf of, the
   Licensor for the purpose of discussing and improving the Work, but
   excluding communication that is conspicuously marked or otherwise
   designated in writing by the copyright owner as "Not a Contribution."

   "Contributor" shall mean Licensor and any individual or Legal Entity
   on behalf of whom a Contribution has been received by Licensor and
   subsequently incorporated within the Work.

2. Grant of Copyright License. Subject to the terms and conditions of
   this License, each Contributor hereby grants to You a perpetual,
   worldwide, non-exclusive, no-charge, royalty-free, irrevocable
   copyright license to reproduce, prepare Derivative Works of,
   publicly display, publicly perform, sublicense, and distribute the
   Work and such Derivative Works in Source or Object form.

3. Grant of Patent License. Subject to the terms and conditions of
   this License, each Contributor hereby grants to You a perpetual,
   worldwide, non-exclusive, no-charge, royalty-free, irrevocable
   (except as stated in this section) patent license to make, have made,
   use, offer to sell, sell, import, and otherwise transfer the Work,
   where such license applies only to those patent claims licensable
   by such Contributor that are necessarily infringed by their
   Contribution(s) alone or by combination of their Contribution(s)
   with the Work to which such Contribution(s) was submitted. If You
   institute patent litigation against any entity (including a
   cross-claim or counterclaim in a lawsuit) alleging that the Work
   or a Contribution incorporated within the Work constitutes direct
   or contributory patent infringement, then any patent licenses
   granted to You under this License for that Work shall terminate
   as of the date such litigation is filed.

4. Redistribution. You may reproduce and distribute copies of the
   Work or Derivative Works thereof in any medium, with or without
   modifications, and in Source or Object form, provided that You
   meet the following conditions:

   (a) You must give any other recipients of the Work or
       Derivative Works a copy of this License; and

   (b) You must cause any modified files to carry prominent notices
       stating that You changed the files; and

   (c) You must retain, in the Source form of any Derivative Works
       that You distribute, all copyright, patent, trademark, and
       attribution notices from the Source form of the Work,
       excluding those notices that do not pertain to any part of
       the Derivative Works; and

   (d) If the Work includes a "NOTICE" text file as part of its
       distribution, then any Derivative Works that You distribute must
       include a readable copy of the attribution notices contained
       within such NOTICE file, excluding those notices that do not
       pertain to any part of the Derivative Works, in at least one
       of the following places: within a NOTICE text file distributed
       as part of the Derivative Works; within the Source form or
       documentation, if provided along with the Derivative Works; or,
       within a display generated by the Derivative Works, if and
       wherever such third-party notices normally appear. The contents
       of the NOTICE file are for informational purposes only and
       do not modify the License. You may add Your own attribution
       notices within Derivative Works that You distribute, alongside
       or as an addendum to the NOTICE text from the Work, provided
       that such additional attribution notices cannot be construed
       as modifying the License.

   You may add Your own copyright statement to Your modifications and
   may provide additional or different license terms and conditions
   for use, reproduction, or distribution of Your modifications, or
   for any such Derivative Works as a whole, provided Your use,
   reproduction, and distribution of the Work otherwise complies with
   the conditions stated in this License.

5. Submission of Contributions. Unless You explicitly state otherwise,
   any Contribution intentionally submitted for inclusion in the Work
   by You to the Licensor shall be under the terms and conditions of
   this License, without any additional terms or conditions.
   Notwithstanding the above, nothing herein shall supersede or modify
   the terms of any separate license agreement you may have executed
   with Licensor regarding such Contributions.

6. Trademarks. This License does not grant permission to use the trade
   names, trademarks, service marks, or product names of the Licensor,
   except as required for reasonable and customary use in describing the
   origin of the Work and reproducing the content of the NOTICE file.

7. Disclaimer of Warranty. Unless required by applicable law or
   agreed to in writing, Licensor provides the Work (and each
   Contributor provides its Contributions) on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
   implied, including, without limitation, any warranties or conditions
   of TITLE, NON-INFRINGEMENT, MERCHANTABILITY, or FITNESS FOR A
   PARTICULAR PURPOSE. You are solely responsible for determining the
   appropriateness of using or redistributing the Work and assume any
   risks associated with Your exercise of permissions under this License.

8. Limitation of Liability. In no event and under no legal theory,
   whether in tort (including negligence), contract, or otherwise,
   unless required by applicable law (such as deliberate and grossly
   negligent acts) or agreed to in writing, shall any Contributor be
   liable to You for damages, including any direct, indirect, special,
   incidental, or consequential damages of any character arising as a
   result of this License or out of the use or inability to use the
   Work (including but not limited to damages for loss of goodwill,
   work stoppage, computer failure or malfunction, or any and all
   other commercial damages or losses), even if such Contributor
   has been advised of the possibility of such damages.

9. Accepting Warranty or Additional Liability. While redistributing
   the Work or Derivative Works thereof, You may choose to offer,
   and charge a fee for, acceptance of support, warranty, indemnity,
   or other liability obligations and/or rights consistent with this
   License. However, in accepting such obligations, You may act only
   on Your own behalf and on Your sole responsibility, not on behalf
   of any other Contributor, and only if You agree to indemnify,
   defend, and hold each Contributor harmless for any liability
   incurred by, or claims asserted against, such Contributor by reason
   of your accepting any such warranty or additional liability.

END OF TERMS AND CONDITIONS
```

### 5. The Unlicense

Applies to `aho-corasick` and `memchr` (`Unlicense OR MIT`).

```text
This is free and unencumbered software released into the public domain.

Anyone is free to copy, modify, publish, use, compile, sell, or
distribute this software, either in source code form or as a compiled
binary, for any purpose, commercial or non-commercial, and by any
means.

In jurisdictions that recognize copyright laws, the author or authors
of this software dedicate any and all copyright interest in the
software to the public domain. We make this dedication for the benefit
of the public at large and to the detriment of our heirs and
successors. We intend this dedication to be an overt act of
relinquishment in perpetuity of all present and future rights to this
software under copyright law.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

For more information, please refer to <http://unlicense.org/>
```

### 6. Unicode License v3

Applies to `unicode-ident` (`(MIT OR Apache-2.0) AND Unicode-3.0`, build-time procedural macro dependency).

```text
UNICODE LICENSE V3

COPYRIGHT AND PERMISSION NOTICE

Copyright © 1991-2023 Unicode, Inc.

NOTICE TO USER: Carefully read the following legal agreement. BY
DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.

Permission is hereby granted, free of charge, to any person obtaining a
copy of data files and any associated documentation (the "Data Files") or
software and any associated documentation (the "Software") to deal in the
Data Files or Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, and/or sell
copies of the Data Files or Software, and to permit persons to whom the
Data Files or Software are furnished to do so, provided that either (a)
this copyright and permission notice appear with all copies of the Data
Files or Software, or (b) this copyright and permission notice appear in
associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF
ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
THIRD PARTY RIGHTS.

IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall
not be used in advertising or otherwise to promote the sale, use or other
dealings in these Data Files or Software without prior written
authorization of the copyright holder.
```
