name = "worktools/cercis_moonbit_apps"

version = "0.1.0"

readme = "README.md"

repository = "https://github.com/worktools/cercis-moonbit-apps"

license = "MIT"

keywords = [ "paas", "wasi", "sqlite", "snapshot", "cow", "moonbit" ]

description = "[Experimental] MoonBit 1.0 full-stack snapshot PaaS exploration (production version: worktools/cercis-apps)"

preferred_target = "native"

import {
  "daqing/sqlite@0.4.0",
  "cc06b/mooncry@0.95.0",
}
