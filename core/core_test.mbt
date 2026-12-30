///|
fn[T] fails(f : () -> T raise @core.CercisError) -> Bool {
  try {
    let _ = f()
    false
  } catch {
    _ => true
  }
}

///|
test "slug validation and wildcard host routing" {
  @core.validate_app_slug("notes")
  @core.validate_app_slug("my-app-2")
  assert_true(fails(() => @core.validate_app_slug("bad--slug")))
  assert_true(fails(() => @core.validate_app_slug("admin")))
  assert_true(fails(() => @core.validate_app_slug("a")))

  let consoles = ["cercis.topix.im"]
  assert_eq(
    @core.classify_host("cercis.topix.im", "apps.topix.im", consoles),
    @core.ControlPlane,
  )
  assert_eq(
    @core.classify_host("notes.apps.topix.im", "apps.topix.im", consoles),
    @core.ActiveApp("notes"),
  )
  assert_eq(
    @core.classify_host("rev7--notes.apps.topix.im", "apps.topix.im", consoles),
    @core.RevisionPreview("notes", 7),
  )
  assert_true(
    fails(() => {
      @core.classify_host("a.b.apps.topix.im", "apps.topix.im", consoles)
    }),
  )
}

///|
test "schedule interval parsing and SQL safety guards" {
  inspect(@core.parse_interval_secs("30s"), content="30")
  inspect(@core.parse_interval_secs("5m"), content="300")
  inspect(@core.parse_interval_secs("1h"), content="3600")
  inspect(@core.parse_interval_secs("24h"), content="86400")
  assert_true(fails(() => @core.parse_interval_secs("10s")))

  assert_true(@core.is_read_only_sql("SELECT * FROM notes LIMIT 10"))
  assert_false(@core.is_read_only_sql("DELETE FROM notes"))
  assert_false(@core.is_read_only_sql("SELECT 1; DROP TABLE notes"))
  assert_eq(@core.detect_destructive_sql("DROP TABLE notes").length(), 1)
  assert_eq(@core.detect_destructive_sql("DELETE FROM notes").length(), 1)
  assert_eq(
    @core.detect_destructive_sql("DELETE FROM notes WHERE id = 1").length(),
    0,
  )
}

///|
test "sealer round-trip and salted password verification" {
  let sealer = @core.SecretSealer::from_master_secret(
    "cercis-moonbit-test-master-secret-key",
  )
  let env_val = sealer.seal("super-secret-value")
  inspect(sealer.open(env_val), content="super-secret-value")

  let ph = @core.hash_password("my-strong-pass-123")
  assert_true(@core.verify_password("my-strong-pass-123", ph))
  assert_false(@core.verify_password("wrong-pass-123", ph))
}

///|
test "manifest json parse and error envelope snapshot" {
  let raw =
    #|{
    #|  "app": { "slug": "notes", "name": "MoonBit Notes" },
    #|  "build": {
    #|    "frontend_cmd": "npm run build",
    #|    "frontend_dir": "dist",
    #|    "wasm_cmd": "moon build --target wasm",
    #|    "wasm_file": "target/wasm/release/build/app.wasm",
    #|    "migrations_dir": "migrations"
    #|  },
    #|  "auth": { "mode": "cercis_users", "allow_signup": true, "protect_api": "required" },
    #|  "schedules": [
    #|    { "name": "nightly", "every": "24h" }
    #|  ]
    #|}
  let m = @core.CercisManifest::parse_json(raw)
  inspect(m.slug, content="notes")
  assert_eq(m.auth_mode, @core.CercisUsers)
  assert_eq(m.auth_protect_api, @core.Required)
  inspect(m.schedules.length(), content="1")
  inspect(m.schedules[0].every_secs, content="86400")
  inspect(m.schedules[0].path, content="/_cercis/cron/nightly")

  let err_json = @core.CercisError::not_found("app 'ghost' not found")
    .to_json_value()
    .stringify()
  inspect(
    err_json,
    content="{\"ok\":false,\"error\":{\"code\":\"E_NOT_FOUND\",\"message\":\"app 'ghost' not found\"}}",
  )
}
