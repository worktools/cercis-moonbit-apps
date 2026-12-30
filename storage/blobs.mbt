///|
/// Content-addressed local blob store for WASI `.wasm` artifacts and static frontend files.

///|
pub struct BlobStore {
  root_dir : String
}

///|
pub fn BlobStore::new(root_dir : String) -> BlobStore {
  { root_dir, }
}

///|
pub fn BlobStore::wasm_path(self : BlobStore, sha256 : String) -> String {
  "\{self.root_dir}/wasm/\{sha256}.wasm"
}

///|
pub fn BlobStore::frontend_dir(self : BlobStore, sha256 : String) -> String {
  "\{self.root_dir}/frontend/\{sha256}"
}

///|
pub async fn BlobStore::put_wasm(
  self : BlobStore,
  bytes : Bytes,
) -> String raise @core.CercisError {
  let digest = @core.sha256_hex(bytes)
  let dir = "\{self.root_dir}/wasm"
  try {
    @fs.mkdir(dir, recursive=true, allow_existing=true)
    @fs.write_binary(
      self.wasm_path(digest),
      bytes,
      create_mode=@fs.CreateMode::CreateOrTruncate,
    )
    digest
  } catch {
    err => raise @core.Internal("write wasm blob: \{err}")
  }
}

///|
pub async fn BlobStore::put_frontend_files(
  self : BlobStore,
  files : Array[(String, Bytes)],
) -> String raise @core.CercisError {
  let hbuf = StringBuilder()
  for f in files {
    let (rel, data) = f
    hbuf.write_string(rel)
    hbuf.write_char(':')
    hbuf.write_string(@core.sha256_hex(data))
    hbuf.write_char('\n')
  }
  let digest = @core.sha256_str_hex(hbuf.to_string())
  let base = self.frontend_dir(digest)
  try {
    @fs.mkdir(base, recursive=true, allow_existing=true)
    for f in files {
      let (rel, data) = f
      if rel.contains("..") || rel.has_prefix("/") {
        continue
      }
      let target = "\{base}/\{rel}"
      match target.rev_find("/") {
        Some(idx) => {
          let parent = target.clamped_view(start=0, end=idx).to_owned()
          @fs.mkdir(parent, recursive=true, allow_existing=true)
        }
        None => ()
      }
      @fs.write_binary(
        target,
        data,
        create_mode=@fs.CreateMode::CreateOrTruncate,
      )
    }
    digest
  } catch {
    err => raise @core.Internal("write frontend bundle: \{err}")
  }
}

///|
pub async fn BlobStore::read_frontend_file(
  self : BlobStore,
  sha256 : String,
  rel_path : String,
) -> (Bytes, String)? {
  if rel_path.contains("..") {
    return None
  }
  let clean = if rel_path.has_prefix("/") {
    rel_path.clamped_view(start=1, end=rel_path.length()).to_owned()
  } else {
    rel_path
  }
  let base = self.frontend_dir(sha256)
  let candidate = if clean.is_empty() {
    "\{base}/index.html"
  } else {
    "\{base}/\{clean}"
  }
  let resolved = try {
    if @fs.exists(candidate) {
      candidate
    } else {
      "\{base}/index.html"
    }
  } catch {
    _ => "\{base}/index.html"
  }
  try {
    let data = @fs.read_binary(resolved)
    Some((data, guess_content_type(resolved)))
  } catch {
    _ => None
  }
}

///|
pub fn guess_content_type(path : String) -> String {
  let lower = path.to_lower()
  if lower.has_suffix(".html") || lower.has_suffix(".htm") {
    "text/html; charset=utf-8"
  } else if lower.has_suffix(".js") || lower.has_suffix(".mjs") {
    "text/javascript; charset=utf-8"
  } else if lower.has_suffix(".css") {
    "text/css; charset=utf-8"
  } else if lower.has_suffix(".json") {
    "application/json; charset=utf-8"
  } else if lower.has_suffix(".svg") {
    "image/svg+xml"
  } else if lower.has_suffix(".png") {
    "image/png"
  } else if lower.has_suffix(".ico") {
    "image/x-icon"
  } else if lower.has_suffix(".wasm") {
    "application/wasm"
  } else {
    "application/octet-stream"
  }
}
