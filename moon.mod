name = "worktools/cercis_moonbit_apps"

version = "0.1.0"

readme = "README.md"

repository = "https://github.com/worktools/cercis-moonbit-apps"

license = "Apache-2.0"

keywords = [ "paas", "wasi", "sqlite", "snapshot", "cow", "moonbit" ]

description = "Single-node full-stack snapshot app platform in MoonBit (Static Frontend + WASI Backend + SQLite CoW Database Branching)"

preferred_target = "native"

import {
  "daqing/sqlite@0.4.0",
  "cc06b/mooncry@0.95.0",
}
