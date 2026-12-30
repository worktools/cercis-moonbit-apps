///|
/// State model and actions for the `respo.mbt` Cercis MoonBit Web Console.

enum ConsoleOp {
  SetTab(String)
  SetApiStatus(String)
  StatesChange(@respo.RespoUpdateState)
}

enum GlobalEvent {}

#derive(Eq)
struct ConsoleStore {
  tab : String
  notice : String
  api_status : String
  states : @respo.RespoStatesTree
}

impl @node.RespoAction for ConsoleOp with build_states_action(cursor, a, j) {
  StatesChange({ cursor, data: a.map(@dom_ffi.js_obscure_to_v), backup: j })
}

fn ConsoleStore::initial() -> ConsoleStore {
  {
    tab: "apps",
    notice: "",
    api_status: "checking /api/v1/health ...",
    states: Default::default(),
  }
}

fn ConsoleStore::update(self : ConsoleStore, op : ConsoleOp) -> ConsoleStore {
  match op {
    SetTab(t) => { ..self, tab: t, notice: "Switched tab: \{t}" }
    SetApiStatus(st) => { ..self, api_status: st }
    StatesChange(change) => { ..self, states: self.states.set_in(change) }
  }
}
