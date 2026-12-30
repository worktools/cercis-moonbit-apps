///|
/// WASI execution runtime for tenant backend `.wasm` modules.
/// Runs `wasmtime run` (or `moonrun`) with a 15-second hard timeout, isolated env vars,
/// preopened app DB directory, and structured HTTP JSON envelope on stdout.

pub(all) struct WasiRequest {
  app_slug : String
  revision_seq : Int
  is_production : Bool
  wasm_path : String
  db_path : String
  http_method : String
  path : String
  request_id : String
  user_id : String?
  user_name : String?
  user_role : String?
  cron_name : String?
  body : String
  extra_env : Map[String, String]
}

pub(all) struct WasiResponse {
  status : Int
  content_type : String
  body : Bytes
  stderr : String
  duration_ms : Int
}

pub async fn invoke_wasi(
  req : WasiRequest,
  timeout_ms? : Int = 15000,
) -> Result[WasiResponse, @core.CercisError] {
  let started = @core.now_ms()
  let env : Map[String, String] = Map([])
  for k, v in req.extra_env {
    env[k] = v
  }
  env["CERCIS_APP_SLUG"] = req.app_slug
  env["CERCIS_REVISION"] = req.revision_seq.to_string()
  env["CERCIS_ENV"] = if req.is_production { "production" } else { "preview" }
  env["CERCIS_METHOD"] = req.http_method
  env["CERCIS_PATH"] = req.path
  env["CERCIS_REQUEST_ID"] = req.request_id
  env["CERCIS_DB_PATH"] = req.db_path
  env["CERCIS_BODY"] = req.body
  match req.user_id {
    Some(v) => env["CERCIS_USER_ID"] = v
    None => ()
  }
  match req.user_name {
    Some(v) => env["CERCIS_USER_NAME"] = v
    None => ()
  }
  match req.user_role {
    Some(v) => env["CERCIS_USER_ROLE"] = v
    None => ()
  }
  match req.cron_name {
    Some(v) => env["CERCIS_CRON_NAME"] = v
    None => ()
  }

  let args : Array[String] = ["run"]
  for k, v in env {
    args.push("--env")
    args.push("\{k}=\{v}")
  }
  args.push(req.wasm_path)

  let res_opt = try {
    @async.with_timeout_opt(timeout_ms, async fn() {
      @process.run(
        "wasmtime",
        args,
        stdout=@process.ProcessOutput::Collect,
        stderr=@process.ProcessOutput::Collect,
        accepted_exit_code=fn(_) { true },
      )
    })
  } catch {
    err =>
      return Err(
        @core.CercisError::internal("spawn wasmtime failed: \{err}"),
      )
  }

  let duration_ms = (@core.now_ms() - started).to_int()
  let proc_res = match res_opt {
    Some(r) => r
    None =>
      return Err(
        @core.CercisError::new(
          "E_TIMEOUT",
          "WASI execution timed out after \{timeout_ms}ms",
        ),
      )
  }

  let stdout_str = try {
    proc_res.stdout_text()
  } catch {
    _ => @utf8.decode_lossy(proc_res.stdout_binary())
  }
  let stderr_str = try {
    proc_res.stderr_text()
  } catch {
    _ => @utf8.decode_lossy(proc_res.stderr_binary())
  }

  if proc_res.exit_code != 0 {
    return Err(
      @core.CercisError::new(
        "E_WASI_TRAP",
        "WASI exited with code \{proc_res.exit_code}: \{stderr_str}",
      ),
    )
  }

  // If stdout is a JSON object containing `status` and `body`, unwrap the HTTP envelope.
  let trimmed = stdout_str.trim().to_owned()
  try {
    let parsed = @json.parse(trimmed)
    match parsed {
      Object(m) =>
        match (m.get("status"), m.get("body")) {
          (Some(Number(st, ..)), Some(bval)) => {
            let ct = match m.get("content_type") {
              Some(String(s)) => s
              _ => "application/json; charset=utf-8"
            }
            let body_str = match bval {
              String(s) => s
              other => other.stringify()
            }
            return Ok({
              status: st.to_int(),
              content_type: ct,
              body: @core.utf8_bytes(body_str),
              stderr: stderr_str,
              duration_ms,
            })
          }
          _ => ()
        }
      _ => ()
    }
  } catch {
    _ => ()
  }

  Ok({
    status: 200,
    content_type: "application/json; charset=utf-8",
    body: @core.utf8_bytes(trimmed),
    stderr: stderr_str,
    duration_ms,
  })
}
