///|
async test "http server end-to-end: auth, app create, CoW deploy, promote, app auth & HTML 404" {
  let tmp = "/tmp/cercis-mbt-server-e2e-\{@core.now_ms()}"
  let state = @server.ServerState::init({
    listen: "127.0.0.1:0",
    base_domain: "apps.topix.test",
    console_hosts: ["cercis.topix.test"],
    public_scheme: "http",
    data_dir: tmp,
    web_dist_dir: None,
    master_secret: "cercis-moonbit-e2e-test-master-key-1234",
    allow_open_registration: true,
  }).unwrap()

  let (srv, bound) = @server.bind_server(state)
  let base = "http://\{bound}"

  @async.with_task_group(async fn(group) {
    group.spawn_bg(
      async fn() {
        srv.run_forever(
          async fn(req, conn) { @server.handle_request(state, req, conn) },
          allow_failure=true,
        )
      },
      no_wait=true,
    )

    // 1. Health check
    let (hresp, hbody) = @http.get("\{base}/api/v1/health")
    assert_eq(hresp.code, 200)
    assert_true(hbody.text().contains("cercis-moonbit-apps"))

    // 2. Register first admin user
    let reg_payload = Json::object(
      Map([
        ("username", Json::string("admin")),
        ("email", Json::string("admin@example.com")),
        ("password", Json::string("admin-pass-1234")),
      ]),
    )
    let (rresp, rbody) = @http.post_json("\{base}/api/v1/auth/register", reg_payload)
    assert_eq(rresp.code, 201)
    let reg_doc = rbody.json()
    let tok = match reg_doc {
      Object(m) =>
        match m.get("session_token") {
          Some(String(s)) => s
          _ => ""
        }
      _ => ""
    }
    assert_true(!tok.is_empty())

    let auth_hdrs : Map[@http.CaseInsensitiveString, String] = Map([
      (@http.CaseInsensitiveString("authorization"), "Bearer \{tok}"),
    ])

    // 3. Create app with cercis_users auth
    let create_app = Json::object(
      Map([
        ("slug", Json::string("notes")),
        ("name", Json::string("MoonBit Notes")),
        ("auth_mode", Json::string("cercis_users")),
        ("auth_protect_api", Json::string("required")),
      ]),
    )
    let (cresp, _) = @http.post_json(
      "\{base}/api/v1/apps",
      create_app,
      headers=auth_hdrs,
    )
    assert_eq(cresp.code, 201)

    // 4. Deploy r1 with HTML + SQL migration + promote
    let deploy_req = Json::object(
      Map([
        ("summary", Json::string("v1")),
        ("index_html", Json::string("<!doctype html><h1>MoonBit Notes v1</h1>")),
        ("promote", Json::boolean(true)),
        (
          "migrations",
          Json::array([
            Json::object(
              Map([
                ("name", Json::string("001_init.sql")),
                (
                  "source",
                  Json::string(
                    "CREATE TABLE notes (id INTEGER PRIMARY KEY, title TEXT);",
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ]),
    )
    let (dresp, _) = @http.post_json(
      "\{base}/api/v1/apps/notes/revisions",
      deploy_req,
      headers=auth_hdrs,
    )
    assert_eq(dresp.code, 201)

    // 5. Tenant homepage & hosted Account Center UI
    let tenant_hdrs : Map[@http.CaseInsensitiveString, String] = Map([
      (@http.CaseInsensitiveString("x-cercis-host"), "notes.apps.topix.test"),
    ])
    let (tresp, tbody) = @http.get("\{base}/", headers=tenant_hdrs)
    assert_eq(tresp.code, 200)
    assert_true(tbody.text().contains("MoonBit Notes v1"))

    let (uiresp, uibody) = @http.get(
      "\{base}/_cercis/auth/ui",
      headers=tenant_hdrs,
    )
    assert_eq(uiresp.code, 200)
    assert_true(uibody.text().contains("change-password"))

    // 6. External `/_cercis/cron/*` is blocked with 403
    let (cron_resp, _) = @http.post_text(
      "\{base}/_cercis/cron/nightly",
      "",
      headers=tenant_hdrs,
    )
    assert_eq(cron_resp.code, 403)

    // 7. Browser HTML 404 on unknown app
    let ghost_hdrs : Map[@http.CaseInsensitiveString, String] = Map([
      (@http.CaseInsensitiveString("x-cercis-host"), "ghost.apps.topix.test"),
      (@http.CaseInsensitiveString("accept"), "text/html"),
    ])
    let (gresp, gbody) = @http.get("\{base}/", headers=ghost_hdrs)
    assert_eq(gresp.code, 404)
    assert_true(gbody.text().contains("cercis logs ghost"))

    srv.close()
  })

  state.close()
  @fs.remove(tmp, recursive=true, allow_missing=true)
}
