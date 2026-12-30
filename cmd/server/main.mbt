///|
/// `cercis-server` — Single-node MoonBit native control plane + wildcard app gateway.

fn opt_str(m : @argparse.Matches, name : String, fallback : String) -> String {
  match m.values.get(name) {
    Some(arr) if !arr.is_empty() => arr[0]
    _ => fallback
  }
}

async fn main {
  let cmd = @argparse.Command::Command(
    "cercis-server",
    about="Cercis MoonBit Apps server (Static Frontend + WASI + SQLite CoW DB)",
    version="0.1.0",
    options=[
      @argparse.OptionArg::OptionArg(
        "listen",
        long="listen",
        default_values=["0.0.0.0:7900"],
        about="Bind address (host:port)",
      ),
      @argparse.OptionArg::OptionArg(
        "base-domain",
        long="base-domain",
        default_values=["apps.localhost"],
        about="Wildcard app base domain (e.g. apps.topix.im)",
      ),
      @argparse.OptionArg::OptionArg(
        "console-hosts",
        long="console-hosts",
        default_values=[""],
        about="Comma-separated control-plane console hosts (e.g. cercis.topix.im)",
      ),
      @argparse.OptionArg::OptionArg(
        "public-scheme",
        long="public-scheme",
        default_values=["http"],
        about="Public URL scheme (http or https)",
      ),
      @argparse.OptionArg::OptionArg(
        "data-dir",
        long="data-dir",
        default_values=["./.cercis-data"],
        about="Persistent data directory (SQLite metadata, CoW DBs, blobs)",
      ),
      @argparse.OptionArg::OptionArg(
        "web-dist",
        long="web-dist",
        default_values=[""],
        about="Optional path to built respo.mbt web/dist directory",
      ),
      @argparse.OptionArg::OptionArg(
        "master-key",
        long="master-key",
        env="CERCIS_MASTER_KEY",
        default_values=["cercis-moonbit-dev-master-key-change-me"],
        about="Master secret key (>= 16 chars)",
      ),
    ],
    flags=[
      @argparse.FlagArg::FlagArg(
        "allow-open-registration",
        long="allow-open-registration",
        about="Allow additional users to self-register beyond the initial admin",
      ),
    ],
  )
  let raw_args = @env.args()
  let argv = if raw_args.length() > 1 { raw_args[1:] } else { [][:] }
  let matches = match cmd.parse_outcome(argv~, env=@env.get_env_vars()) {
    @argparse.Parsed(m) => m
    @argparse.Help(text) => {
      println(text)
      return
    }
    @argparse.Version(text) => {
      println(text)
      return
    }
    @argparse.Failed(err) => {
      println("error: \{err}")
      @env.exit(2)
    }
  }

  let base_domain = opt_str(matches, "base-domain", "apps.localhost")
  let ch_raw = opt_str(matches, "console-hosts", "")
  let console_hosts : Array[String] = if ch_raw.trim().is_empty() {
    [base_domain]
  } else {
    ch_raw
      .split(",")
      .map(fn(v) { v.trim().to_owned() })
      .filter(fn(s) { !s.is_empty() })
      .collect()
  }
  let web_dist_raw = opt_str(matches, "web-dist", "")
  let web_dist_dir : String? = if web_dist_raw.trim().is_empty() {
    None
  } else {
    Some(web_dist_raw)
  }
  let allow_open = matches.flags.get("allow-open-registration").unwrap_or(false)

  let state = match
    @server.ServerState::init({
      listen: opt_str(matches, "listen", "0.0.0.0:7900"),
      base_domain,
      console_hosts,
      public_scheme: opt_str(matches, "public-scheme", "http"),
      data_dir: opt_str(matches, "data-dir", "./.cercis-data"),
      web_dist_dir,
      master_secret: opt_str(
        matches,
        "master-key",
        "cercis-moonbit-dev-master-key-change-me",
      ),
      allow_open_registration: allow_open,
    }) {
    Ok(s) => s
    Err(e) => {
      println("fatal: \{e.code}: \{e.message}")
      @env.exit(1)
    }
  }

  @server.serve(state) catch {
    err => {
      println("server stopped with error: \{err}")
      @env.exit(1)
    }
  }
}
