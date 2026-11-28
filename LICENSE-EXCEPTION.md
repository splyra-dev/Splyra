# Additional Permission under GNU GPL version 3 section 7 (Script & Standalone Module Exception)

Copyright (C) 2026 splyra-dev & Splyra Contributors

The core Splyra engine (`app/`, `stub/`) is licensed under the GNU General Public License version 3 (`LICENSE`).

As a special exception to the terms and conditions of version 3 of the GNU General Public License, you are granted an additional permission under Section 7 as follows:

1. **User Lua Scripts and `.sly` Bundles**:
   Lua scripts (`.lua`), compiled LuaJIT bytecode (`.luac`), `.sly` project bundles, and resource/DEX/SO assets authored by you and executed by or loaded into Splyra are NOT considered derivative works of Splyra for the purpose of GPL-3.0 source distribution obligations, solely because they invoke Splyra's documented runtime APIs (`Native`, `Java`, `Il2Cpp`, `Dex`, `Ui`, `Bundle`, etc.). You may license, keep closed-source, or distribute your own scripts and bundles under any license terms you choose.

2. **Standalone Module APKs Built with `splyra build`**:
   If you package your own unmodified-core project into a standalone Xposed module APK using an unmodified official `:stub` binary and the `splyra build` CLI tool (which only replaces manifest metadata, icons, scope lists, and embedded script/resource bundles), the resulting standalone APK does not require you to open-source your embedded Lua scripts, custom `.dex`, or custom `.so` assets under GPL-3.0, **provided that**:
   - You have NOT modified Splyra's core engine, Kotlin bridge, or `:stub` source code without making those Splyra modifications available under GPL-3.0; and
   - You preserve Splyra's copyright notices, GPL-3.0 notice, and `NOTICE` attributions when redistributing the APK.

3. **MIT-Licensed Components**:
   The following components in this repository are separately licensed under the permissive MIT License (see their respective `LICENSE` files / SPDX headers) and may be reused freely under MIT terms:
   - `splyra` CLI tool (`# SPDX-License-Identifier: MIT`)
   - `lua-stubs/` LuaLS type definitions (`lua-stubs/LICENSE`)
   - `examples/` sample Lua scripts (`examples/LICENSE`)
