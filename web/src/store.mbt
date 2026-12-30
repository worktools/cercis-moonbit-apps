///|
/// State model and actions for the interactive `respo.mbt` Cercis MoonBit Web Console.

///|
enum ConsoleOp {
  SetUsername(String)
  SetEmail(String)
  SetPassword(String)
  SetCliCode(String)
  SetSelectedApp(String)
  SetNotice(String)
  Hydrate(auth_user~ : String, bootstrap~ : Bool, apps_summary~ : String)
  SetAppDetail(String)
  StatesChange(@respo.RespoUpdateState)
}

///|
enum GlobalEvent {}

///|
#derive(Eq)
struct ConsoleStore {
  auth_user : String
  bootstrap_needed : Bool
  username_draft : String
  email_draft : String
  password_draft : String
  cli_code_draft : String
  apps_summary : String
  selected_slug : String
  app_detail : String
  notice : String
  states : @respo.RespoStatesTree
}

///|
#warnings("-unused_value")
impl @node.RespoAction for ConsoleOp with fn build_states_action(cursor, a, j) {
  StatesChange({ cursor, data: a.map(@dom_ffi.js_obscure_to_v), backup: j, })
}

///|
fn ConsoleStore::initial() -> ConsoleStore {
  {
    auth_user: "",
    bootstrap_needed: false,
    username_draft: "",
    email_draft: "",
    password_draft: "",
    cli_code_draft: "",
    apps_summary: "Loading applications...",
    selected_slug: "",
    app_detail: "",
    notice: "",
    states: Default::default(),
  }
}

///|
fn ConsoleStore::update(self : ConsoleStore, op : ConsoleOp) -> ConsoleStore {
  match op {
    SetUsername(v) => { ..self, username_draft: v, }
    SetEmail(v) => { ..self, email_draft: v, }
    SetPassword(v) => { ..self, password_draft: v, }
    SetCliCode(v) => { ..self, cli_code_draft: v, }
    SetSelectedApp(s) => { ..self, selected_slug: s, }
    SetNotice(msg) => { ..self, notice: msg, }
    Hydrate(auth_user~, bootstrap~, apps_summary~) =>
      { ..self, auth_user, bootstrap_needed: bootstrap, apps_summary, }
    SetAppDetail(detail) => { ..self, app_detail: detail, }
    StatesChange(change) => { ..self, states: self.states.set_in(change), }
  }
}
