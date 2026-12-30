///|
/// Interactive `respo.mbt` Web Console for `cercis-moonbit-apps` (JS target).
/// Connects to `/api/v1/auth/*`, `/api/v1/apps`, SQLite CoW snapshots, and CLI device auth.

///|
using @respo_css {respo_style}

///|
extern "js" fn js_bootstrap_console(
  on_hydrated : (String, Bool, String) -> Unit,
) -> Unit =
  #| (cb) => {
  #|   Promise.all([
  #|     fetch("/api/v1/auth/me").then(r => r.json()).catch(() => ({})),
  #|     fetch("/api/v1/apps").then(r => r.json()).catch(() => ({}))
  #|   ]).then(([me, appsDoc]) => {
  #|     const uname = (me && me.authenticated && me.user) ? (me.user.username + " (" + me.user.role + ")") : "";
  #|     const boot = Boolean(me && me.bootstrap_needed);
  #|     const apps = (appsDoc && Array.isArray(appsDoc.apps)) ? appsDoc.apps : [];
  #|     const summary = apps.length === 0
  #|       ? "No applications yet. Run `cercis init` and `cercis deploy --create-if-missing`."
  #|       : apps.map(a => `${a.slug}  [active=${a.active_revision_seq ? "r" + a.active_revision_seq : "none"}]  ${a.active_url}  (auth=${a.auth_mode})`).join("\n");
  #|     cb(uname, boot, summary);
  #|   });
  #| }

///|
extern "js" fn js_submit_auth(
  is_register : Bool,
  username : String,
  email : String,
  password : String,
  on_done : (String) -> Unit,
) -> Unit =
  #| (isReg, username, email, password, cb) => {
  #|   const url = isReg ? "/api/v1/auth/register" : "/api/v1/auth/login";
  #|   fetch(url, {
  #|     method: "POST",
  #|     headers: { "content-type": "application/json" },
  #|     body: JSON.stringify({ username, email, password })
  #|   }).then(r => r.json()).then(d => {
  #|     cb(d.ok ? "Signed in as " + d.user.username : ((d.error && d.error.message) || "Auth failed"));
  #|   }).catch(e => cb(String(e)));
  #| }

///|
extern "js" fn js_approve_cli_code(
  user_code : String,
  on_done : (String) -> Unit,
) -> Unit =
  #| (user_code, cb) => {
  #|   fetch("/api/v1/auth/cli-device/approve", {
  #|     method: "POST",
  #|     headers: { "content-type": "application/json" },
  #|     body: JSON.stringify({ user_code })
  #|   }).then(r => r.json()).then(d => {
  #|     cb(d.ok ? "Approved CLI device code " + user_code : ((d.error && d.error.message) || "Approve failed"));
  #|   }).catch(e => cb(String(e)));
  #| }

///|
extern "js" fn js_load_app_detail(
  slug : String,
  on_done : (String) -> Unit,
) -> Unit =
  #| (slug, cb) => {
  #|   if (!slug) { cb(""); return; }
  #|   Promise.all([
  #|     fetch(`/api/v1/apps/${slug}`).then(r => r.json()),
  #|     fetch(`/api/v1/apps/${slug}/db/tables`).then(r => r.json()),
  #|     fetch(`/api/v1/apps/${slug}/db/snapshots`).then(r => r.json()),
  #|     fetch(`/api/v1/apps/${slug}/errors`).then(r => r.json())
  #|   ]).then(([info, tbls, snaps, errs]) => {
  #|     cb(JSON.stringify({ app: info.app, revisions: info.revisions, tables: tbls.tables, snapshots: snaps.snapshots, errors: errs.errors }, null, 2));
  #|   }).catch(e => cb(String(e)));
  #| }

///|
extern "js" fn js_app_action(
  url : String,
  payload_json : String,
  on_done : (String) -> Unit,
) -> Unit =
  #| (url, body, cb) => {
  #|   fetch(url, {
  #|     method: "POST",
  #|     headers: { "content-type": "application/json" },
  #|     body
  #|   }).then(r => r.json()).then(d => {
  #|     cb(d.ok ? "OK: " + url : ((d.error && d.error.message) || "Request failed"));
  #|   }).catch(e => cb(String(e)));
  #| }

///|
fn view(
  store : ConsoleStore,
  on_refresh : () -> Unit,
) -> @node.RespoNode[ConsoleOp, GlobalEvent] raise @node.RespoCommonError {
  if false {
    raise @node.RespoCommonError("unreachable")
  }
  let card_style = respo_style(
    padding=Px(18),
    border_radius=16.0,
    background_color=RawString("#ffffff"),
    margin_bottom=Px(14),
  )

  let header = @node.div(class_name="cercis-brand-bar", style=card_style, [
    @node.div(
      style=respo_style(
        display=Flex,
        align_items=Center,
        gap=Px(12),
        margin_bottom=Px(6),
      ),
      [
        @node.span(class_name="cercis-logo-mark", []),
        @node.h2(style=respo_style(margin=Px(0)), [
          @node.text_node("Cercis MoonBit Apps"),
        ]),
        @node.span(
          style=respo_style(
            padding=Px(4),
            border_radius=999.0,
            background_color=RawString("#eef2ff"),
            color=RawString("#4f46e5"),
            font_size=12U,
          ),
          [@node.text_node("Respo.mbt · Experimental")],
        ),
      ],
    ),
    @node.div(style=respo_style(color=RawString("#475569"), font_size=13U), [
      @node.text_node(
        if store.auth_user.is_empty() {
          if store.bootstrap_needed {
            "First-time setup: register the initial Admin account below."
          } else {
            "Sign in to inspect SQLite CoW apps, approve `cercis login`, or manage snapshots."
          }
        } else {
          "Signed in: \{store.auth_user}"
        },
      ),
    ]),
    if !store.notice.is_empty() {
      @node.div(
        style=respo_style(
          margin_top=Px(10),
          padding=Px(10),
          border_radius=10.0,
          background_color=RawString("#eef2ff"),
          color=RawString("#4f46e5"),
          font_size=13U,
        ),
        [@node.text_node(store.notice)],
      )
    } else {
      @node.span([])
    },
  ])

  let auth_panel = if store.auth_user.is_empty() {
    @node.div(style=card_style, [
      @node.div(
        style=respo_style(display=Flex, gap=Px(8), margin_bottom=Px(10)),
        [
          @node.input(
            value=store.username_draft,
            placeholder="username",
            class_name=@respo.ui_input,
            on_input=fn(e, d) raise @node.RespoCommonError {
              if e is Input(value~, ..) {
                d.run(SetUsername(value))
              }
            },
          ),
          if store.bootstrap_needed {
            @node.input(
              value=store.email_draft,
              placeholder="email (optional)",
              class_name=@respo.ui_input,
              on_input=fn(e, d) raise @node.RespoCommonError {
                if e is Input(value~, ..) {
                  d.run(SetEmail(value))
                }
              },
            )
          } else {
            @node.span([])
          },
          @node.input(
            value=store.password_draft,
            placeholder="password (>= 8 chars)",
            attrs=Map([("type", "password")]),
            class_name=@respo.ui_input,
            on_input=fn(e, d) raise @node.RespoCommonError {
              if e is Input(value~, ..) {
                d.run(SetPassword(value))
              }
            },
          ),
          @node.button(
            inner_text=if store.bootstrap_needed {
              "Bootstrap Admin"
            } else {
              "Sign In"
            },
            class_name=@respo.ui_button_primary,
            on_click=fn(_e, d) {
              js_submit_auth(
                store.bootstrap_needed,
                store.username_draft,
                store.email_draft,
                store.password_draft,
                fn(msg) {
                  d.run(SetNotice(msg)) catch {
                    _ => ()
                  }
                  on_refresh()
                },
              )
            },
          ),
        ],
      ),
    ])
  } else {
    @node.div(style=card_style, [
      @node.div(
        style=respo_style(display=Flex, gap=Px(8), margin_bottom=Px(10)),
        [
          @node.input(
            value=store.cli_code_draft,
            placeholder="CLI code (e.g. ABCD-1234 from `cercis login`)",
            class_name=@respo.ui_input,
            on_input=fn(e, d) raise @node.RespoCommonError {
              if e is Input(value~, ..) {
                d.run(SetCliCode(value))
              }
            },
          ),
          @node.button(
            inner_text="Approve CLI Login",
            class_name=@respo.ui_button_primary,
            on_click=fn(_e, d) {
              js_approve_cli_code(store.cli_code_draft, fn(msg) {
                d.run(SetNotice(msg)) catch {
                  _ => ()
                }
              })
            },
          ),
          @node.button(inner_text="Refresh", class_name=@respo.ui_button, on_click=fn(
            _e,
            _d,
          ) {
            on_refresh()
          }),
        ],
      ),
      @node.pre(
        inner_text=store.apps_summary,
        style=respo_style(
          padding=Px(12),
          border_radius=8.0,
          background_color=RawString("#f8fafc"),
          font_size=12U,
        ),
      ),
      @node.div(style=respo_style(display=Flex, gap=Px(8), margin_top=Px(10)), [
        @node.input(
          value=store.selected_slug,
          placeholder="Inspect app slug (e.g. notes)",
          class_name=@respo.ui_input,
          on_input=fn(e, d) raise @node.RespoCommonError {
            if e is Input(value~, ..) {
              d.run(SetSelectedApp(value))
            }
          },
        ),
        @node.button(
          inner_text="Inspect DB & Revisions",
          class_name=@respo.ui_button,
          on_click=fn(_e, d) {
            js_load_app_detail(store.selected_slug, fn(txt) {
              d.run(SetAppDetail(txt)) catch {
                _ => ()
              }
            })
          },
        ),
        @node.button(
          inner_text="+ CoW DB Snapshot",
          class_name=@respo.ui_button,
          on_click=fn(_e, d) {
            if !store.selected_slug.is_empty() {
              js_app_action(
                "/api/v1/apps/\{store.selected_slug}/db/snapshots",
                "{\"label\":\"console\"}",
                fn(msg) {
                  d.run(SetNotice(msg)) catch {
                    _ => ()
                  }
                  js_load_app_detail(store.selected_slug, fn(txt) {
                    d.run(SetAppDetail(txt)) catch {
                      _ => ()
                    }
                  })
                },
              )
            }
          },
        ),
        @node.button(
          inner_text="Prune Old Previews",
          class_name=@respo.ui_button,
          on_click=fn(_e, d) {
            if !store.selected_slug.is_empty() {
              js_app_action(
                "/api/v1/apps/\{store.selected_slug}/revisions/prune",
                "{\"keep\":3}",
                fn(msg) {
                  d.run(SetNotice(msg)) catch {
                    _ => ()
                  }
                  js_load_app_detail(store.selected_slug, fn(txt) {
                    d.run(SetAppDetail(txt)) catch {
                      _ => ()
                    }
                  })
                },
              )
            }
          },
        ),
      ]),
      if !store.app_detail.is_empty() {
        @node.pre(
          inner_text=store.app_detail,
          style=respo_style(
            margin_top=Px(10),
            padding=Px(12),
            border_radius=8.0,
            background_color=RawString("#f8fafc"),
            font_size=12U,
          ),
        )
      } else {
        @node.span([])
      },
    ])
  }

  @node.div(
    class_name=@respo.ui_global,
    style=respo_style(padding=Px(20), max_width=Px(920)),
    [header, auth_panel],
  )
}

///|
fn main {
  let window = @dom_ffi.window()
  if window.document().query_selector(".app") is Some(mount_target) {
    let mount_target = mount_target.reinterpret_as_node()
    let app : @respo.RespoApp[ConsoleStore] = {
      store: Ref(ConsoleStore::initial()),
      mount_target,
      storage_key: "cercis-moonbit-console",
    }
    let refresh = fn() {
      js_bootstrap_console(fn(uname, boot, summary) {
        app.store.val = app.store.val.update(
          Hydrate(auth_user=uname, bootstrap=boot, apps_summary=summary),
        )
        @respo.mark_need_rerender()
      })
    }
    refresh()
    app.render_loop(
      fn() raise @node.RespoCommonError { view(app.store.val, refresh) },
      fn(op) { app.store.val = app.store.val.update(op) },
    )
  }
}
