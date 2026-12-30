///|
/// `respo.mbt` Web Console for `cercis-moonbit-apps` (JS target).

using @respo_css {respo_style}

extern "js" fn fetch_health_js(on_done : (String) -> Unit) -> Unit =
  #| (onDone) => {
  #|   fetch("/api/v1/health")
  #|     .then(r => r.json())
  #|     .then(d => onDone("Online · " + (d.engine || "cercis-moonbit-apps") + " · " + (d.storage || "sqlite3-cow") + " (" + (d.base_domain || "apps.localhost") + ")"))
  #|     .catch(e => onDone("Offline: " + String(e)));
  #| }

fn view(
  store : ConsoleStore,
) -> @node.RespoNode[ConsoleOp, GlobalEvent] raise @node.RespoCommonError {
  if false {
    raise @node.RespoCommonError("unreachable")
  }
  let tab_btn = fn(id : String, label : String) {
    let active = store.tab == id
    @node.button(
      inner_text=label,
      class_name=@respo.ui_button,
      style=respo_style(
        padding=Px(8),
        border_radius=8.0,
        cursor=Pointer,
        background_color=if active {
          RawString("#2563eb")
        } else {
          RawString("#f1f5f9")
        },
        color=if active {
          RawString("#ffffff")
        } else {
          RawString("#0f172a")
        },
      ),
      on_click=fn(_e, dispatch) raise @node.RespoCommonError {
        dispatch.run(SetTab(id))
      },
    )
  }

  let body_text = match store.tab {
    "apps" =>
      "Apps & SQLite CoW Snapshots: use `cercis init`, `cercis deploy --create-if-missing`, `cercis promote <slug> <rev>`, and `cercis rollback <slug>`."
    "db" =>
      "Per-App SQLite CoW Branching: every preview revision forks `app_<slug>_prod.db` via APFS/Btrfs reflink with checksummed `.sql` migrations & instant snapshots."
    "cron" =>
      "Scheduled WASI Tasks: declare `schedules` in `cercis.json`; the MoonBit async server triggers `/_cercis/cron/<name>` on schedule while blocking external access (403)."
    _ =>
      "Per-App Isolated Auth: enable `auth.mode = \"cercis_users\"` to host `/_cercis/auth/ui` Account Center backed by `_cercis_auth_*` tables inside each app's SQLite DB."
  }

  @node.div(
    class_name=@respo.ui_global,
    style=respo_style(padding=Px(24), max_width=Px(880)),
    [
      @node.div(
        style=respo_style(
          padding=Px(16),
          border_radius=12.0,
          background_color=RawString("#ffffff"),
          margin_bottom=Px(14),
        ),
        [
          @node.h2([@node.text_node("Cercis MoonBit Apps · Respo.mbt Console")]),
          @node.div(
            style=respo_style(color=RawString("#2563eb"), font_size=13U),
            [@node.text_node(store.api_status)],
          ),
        ],
      ),
      @node.div(
        style=respo_style(display=Flex, gap=Px(8), margin_bottom=Px(14)),
        [
          tab_btn("apps", "Apps & Snapshots"),
          tab_btn("db", "SQLite CoW DB"),
          tab_btn("cron", "WASI Cron"),
          tab_btn("auth", "App Auth UI"),
        ],
      ),
      @node.div(
        style=respo_style(
          padding=Px(18),
          border_radius=12.0,
          background_color=RawString("#ffffff"),
        ),
        [
          @node.p([@node.text_node(body_text)]),
          @node.p(
            style=respo_style(color=RawString("#64748b"), font_size=12U),
            [
              @node.text_node(
                if store.notice.is_empty() {
                  "Built with MoonBit 1.0 + tiye/respo + tiye/respo_css"
                } else {
                  store.notice
                },
              ),
            ],
          ),
        ],
      ),
    ],
  )
}

fn main {
  let window = @dom_ffi.window()
  if window.document().query_selector(".app") is Some(mount_target) {
    let mount_target = mount_target.reinterpret_as_node()
    let app : @respo.RespoApp[ConsoleStore] = {
      store: Ref(ConsoleStore::initial()),
      mount_target,
      storage_key: "cercis-moonbit-console",
    }
    fetch_health_js(fn(status) {
      app.store.val = app.store.val.update(SetApiStatus(status))
    })
    app.render_loop(
      fn() raise @node.RespoCommonError { view(app.store.val) },
      fn(op) { app.store.val = app.store.val.update(op) },
    )
  }
}
