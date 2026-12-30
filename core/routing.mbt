///|
/// Subdomain slug validation, wildcard host routing (`rev<seq>--<slug>.<base_domain>`),
/// schedule interval parsing, and SQL safety guards.

let reserved_slugs : Array[String] = [
  "admin", "api", "app", "apps", "auth", "cercis", "console", "dashboard",
  "docs", "health", "internal", "login", "mail", "metrics", "static", "status",
  "system", "www",
]

///|
/// Validate an application slug (`^[a-z0-9]+(-[a-z0-9]+)*$`, 2..=48 chars, no `--`).
pub fn validate_app_slug(slug : String) -> Result[Unit, CercisError] {
  let len = slug.length()
  if len < 2 || len > 48 {
    return Err(
      CercisError::bad_request("app slug must be between 2 and 48 characters"),
    )
  }
  if slug.contains("--") {
    return Err(
      CercisError::bad_request(
        "app slug must not contain '--' (reserved for rev<seq>--<slug> preview routing)",
      ),
    )
  }
  if slug.has_prefix("-") || slug.has_suffix("-") {
    return Err(
      CercisError::bad_request("app slug must not start or end with '-'"),
    )
  }
  for c in slug {
    let ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-'
    if !ok {
      return Err(
        CercisError::bad_request("app slug must match ^[a-z0-9]+(-[a-z0-9]+)*$"),
      )
    }
  }
  if reserved_slugs.contains(slug) {
    return Err(
      CercisError::bad_request("app slug '\{slug}' is reserved by the platform"),
    )
  }
  Ok(())
}

fn strip_port(raw : String) -> String {
  match raw.find(":") {
    Some(idx) => raw.clamped_view(start=0, end=idx).to_owned()
    None => raw
  }
}

fn trim_trailing_dot(s : String) -> String {
  if s.has_suffix(".") && s.length() > 0 {
    s.clamped_view(start=0, end=s.length() - 1).to_owned()
  } else {
    s
  }
}

fn parse_positive_int(s : String) -> Int? {
  if s.is_empty() {
    return None
  }
  let mut acc = 0
  for c in s {
    if c < '0' || c > '9' {
      return None
    }
    acc = acc * 10 + (c.to_int() - '0'.to_int())
  }
  if acc <= 0 {
    None
  } else {
    Some(acc)
  }
}

///|
/// Classify an HTTP `Host` header against `base_domain` and `console_hosts`.
pub fn classify_host(
  raw_host : String,
  base_domain : String,
  console_hosts : Array[String],
) -> Result[HostRoute, CercisError] {
  let host = trim_trailing_dot(strip_port(raw_host)).to_lower()
  let base = trim_trailing_dot(strip_port(base_domain)).to_lower()

  let mut is_console = host.is_empty() ||
    host == base ||
    host == "localhost" ||
    host == "127.0.0.1"
  if !is_console {
    for ch in console_hosts {
      if trim_trailing_dot(strip_port(ch)).to_lower() == host {
        is_console = true
        break
      }
    }
  }
  if is_console {
    return Ok(ControlPlane)
  }

  let suffix = ".\{base}"
  if !host.has_suffix(suffix) {
    return Err(
      CercisError::not_found(
        "unrecognized host '\{host}' (expected '\{base}' or '*. \{base}')",
      ),
    )
  }
  let label = host.clamped_view(start=0, end=host.length() - suffix.length()).to_owned()
  if label.is_empty() || label.contains(".") {
    return Err(
      CercisError::bad_request(
        "multi-level subdomain '\{host}' is not covered by '*. \{base}'",
      ),
    )
  }

  match label.find("--") {
    Some(idx) => {
      let rev_part = label.clamped_view(start=0, end=idx).to_owned()
      let slug_part = label.clamped_view(start=idx + 2).to_owned()
      let seq_str = if rev_part.has_prefix("rev") {
        rev_part.clamped_view(start=3).to_owned()
      } else if rev_part.has_prefix("r") {
        rev_part.clamped_view(start=1).to_owned()
      } else {
        return Err(
          CercisError::bad_request(
            "invalid preview prefix '\{rev_part}': expected 'rev<seq>--<slug>'",
          ),
        )
      }
      let seq = match parse_positive_int(seq_str) {
        Some(n) => n
        None =>
          return Err(
            CercisError::bad_request("invalid revision sequence '\{rev_part}'"),
          )
      }
      match validate_app_slug(slug_part) {
        Err(e) => Err(e)
        Ok(_) => Ok(RevisionPreview(slug_part, seq))
      }
    }
    None =>
      match validate_app_slug(label) {
        Err(e) => Err(e)
        Ok(_) => Ok(ActiveApp(label))
      }
  }
}

///|
/// Parse human schedule intervals (`"30s"`, `"5m"`, `"1h"`, `"24h"`, `"7d"`). Minimum 30s.
pub fn parse_interval_secs(raw : String) -> Result[Int, CercisError] {
  let s = raw.trim().to_owned().to_lower()
  if s.is_empty() {
    return Err(CercisError::bad_request("schedule interval cannot be empty"))
  }
  let (num_str, mult) = if s.has_suffix("s") {
    (s.clamped_view(start=0, end=s.length() - 1).to_owned(), 1)
  } else if s.has_suffix("m") {
    (s.clamped_view(start=0, end=s.length() - 1).to_owned(), 60)
  } else if s.has_suffix("h") {
    (s.clamped_view(start=0, end=s.length() - 1).to_owned(), 3600)
  } else if s.has_suffix("d") {
    (s.clamped_view(start=0, end=s.length() - 1).to_owned(), 86400)
  } else {
    (s, 1)
  }
  let n = match parse_positive_int(num_str) {
    Some(v) => v
    None =>
      return Err(
        CercisError::bad_request(
          "invalid schedule interval '\{raw}': use e.g. '60s', '5m', '1h', '24h'",
        ),
      )
  }
  let secs = n * mult
  if secs < 30 {
    return Err(
      CercisError::bad_request(
        "schedule interval '\{raw}' (\{secs}s) is too frequent; minimum is 30s",
      ),
    )
  }
  Ok(secs)
}

///|
/// Check whether a SQL query is strictly read-only (`SELECT`, `PRAGMA`, `EXPLAIN`, `WITH`).
pub fn is_read_only_sql(sql : String) -> Bool {
  let trimmed = sql.trim().to_owned().to_lower()
  if trimmed.is_empty() {
    return false
  }
  // Reject multi-statement smuggling via semicolons followed by non-whitespace.
  let parts : Array[String] = trimmed
    .split(";")
    .map(fn(v) { v.trim().to_owned() })
    .filter(fn(s) { !s.is_empty() })
    .collect()
  if parts.is_empty() || parts.length() > 1 {
    return false
  }
  let stmt = parts[0]
  stmt.has_prefix("select ") ||
  stmt.has_prefix("pragma ") ||
  stmt.has_prefix("explain ") ||
  (stmt.has_prefix("with ") &&
  !stmt.contains("insert ") &&
  !stmt.contains("update ") &&
  !stmt.contains("delete ") &&
  !stmt.contains("drop "))
}

///|
/// Detect destructive SQL statements (`DROP TABLE`, `TRUNCATE`, unfiltered `DELETE FROM`).
pub fn detect_destructive_sql(sql : String) -> Array[String] {
  let findings : Array[String] = []
  for raw_stmt in sql.split(";") {
    let stmt = raw_stmt.trim().to_owned()
    if stmt.is_empty() {
      continue
    }
    let lower = stmt.to_lower()
    if lower.contains("drop table") || lower.contains("drop index") {
      findings.push("destructive DDL: \{stmt}")
    } else if lower.contains("truncate ") {
      findings.push("destructive TRUNCATE: \{stmt}")
    } else if lower.has_prefix("delete ") && !lower.contains(" where ") {
      findings.push("unfiltered DELETE without WHERE: \{stmt}")
    }
  }
  findings
}
