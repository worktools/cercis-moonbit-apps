///|
async test "sqlite platform store, CoW DB fork, migrations, snapshot & restore" {
  let tmp = "/tmp/cercis-mbt-storage-test-\{@core.now_ms()}"
  @fs.mkdir(tmp, recursive=true, allow_existing=true)

  // 1. PlatformStore: first user becomes Admin, app + revision lifecycle.
  let store = @storage.PlatformStore::open("\{tmp}/platform_meta.db").unwrap()
  let ph = @core.hash_password("admin-pass-1234").unwrap()
  let admin = store.create_user("admin", "admin@example.com", ph).unwrap()
  assert_eq(admin.role, @core.UserRole::Admin)

  let db_mgr = @storage.AppDbManager::new("\{tmp}/dbs")
  let prod_path = db_mgr.prod_db_path("notes")
  db_mgr.ensure_app_db(prod_path).unwrap()

  let app = store.create_app(
    "notes",
    "Notes",
    admin.id,
    prod_path,
    "/api/",
    @core.AppAuthMode::CercisUsers,
    true,
    @core.AppApiProtect::Required,
  ).unwrap()
  assert_eq(app.slug, "notes")

  // 2. Apply SQL migration to prod DB & insert a row.
  let migs = [
    (
      "001_init.sql",
      "CREATE TABLE notes (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL); INSERT INTO notes (title) VALUES ('prod-note-1');",
    ),
  ]
  let (applied, skipped) = @storage.apply_sql_migrations(prod_path, migs, false).unwrap()
  assert_eq(applied.length(), 1)
  assert_eq(skipped.length(), 0)

  // Re-applying is idempotent!
  let (applied2, skipped2) = @storage.apply_sql_migrations(prod_path, migs, false).unwrap()
  assert_eq(applied2.length(), 0)
  assert_eq(skipped2.length(), 1)

  // 3. CoW Fork to preview r1 -> write on preview -> prod stays untouched!
  let r1_path = db_mgr.preview_db_path("notes", 1)
  let clone_mode = db_mgr.fork_db_cow(prod_path, r1_path).unwrap()
  assert_true(clone_mode == "reflink" || clone_mode == "copy")
  let _ = @storage.query_app_sql(
    r1_path,
    "INSERT INTO notes (title) VALUES ('preview-only')",
    true,
  ).unwrap()
  let prod_tables = @storage.list_app_tables(prod_path).unwrap()
  let r1_tables = @storage.list_app_tables(r1_path).unwrap()
  assert_eq(prod_tables[0], ("notes", 1))
  assert_eq(r1_tables[0], ("notes", 2))

  // 4. Snapshot & Restore!
  let (snap_name, _) = db_mgr.create_snapshot("notes", "before_del").unwrap()
  let _ = @storage.query_app_sql(
    prod_path,
    "DELETE FROM notes WHERE id = 1",
    true,
  ).unwrap()
  assert_eq(@storage.list_app_tables(prod_path).unwrap()[0], ("notes", 0))
  let _ = db_mgr.restore_snapshot("notes", snap_name).unwrap()
  assert_eq(@storage.list_app_tables(prod_path).unwrap()[0], ("notes", 1))

  // 5. Per-app isolated end-user auth!
  let u_hash = @core.hash_password("enduser-pass-99").unwrap()
  let eu = @storage.app_auth_create_user(
    prod_path,
    "alice",
    "alice@example.com",
    u_hash,
    "member",
  ).unwrap()
  let authed = @storage.app_auth_authenticate(
    prod_path,
    "alice",
    "enduser-pass-99",
  ).unwrap()
  assert_eq(authed.id, eu.id)

  store.close()
  @fs.remove(tmp, recursive=true, allow_missing=true)
}
