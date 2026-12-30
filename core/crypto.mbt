///|
/// Pure-MoonBit cryptographic helpers powered by `cc06b/mooncry`.

pub fn utf8_bytes(s : String) -> Bytes {
  @utf8.encode(s)
}

pub fn sha256_hex(data : Bytes) -> String {
  @lib.bytes_to_hex(@lib.sha256(data))
}

pub fn sha256_str_hex(s : String) -> String {
  sha256_hex(utf8_bytes(s))
}

pub fn random_bytes(len : Int) -> Bytes {
  match @env.rand(len) {
    Some(b) => b
    None => {
      let seed = "cercis-fallback-\{now_ms()}-\{len}"
      let h = @lib.sha256(utf8_bytes(seed))
      let out : Array[Byte] = []
      for i = 0; i < len; i = i + 1 {
        out.push(h[i % h.length()])
      }
      Bytes::from_array(out)
    }
  }
}

pub fn random_hex(num_bytes : Int) -> String {
  @lib.bytes_to_hex(random_bytes(num_bytes))
}

///|
/// Generate a platform Personal Access Token (`cercis_pat_<hex>`, prefix).
pub fn generate_api_token() -> (String, String) {
  let full = "cercis_pat_\{random_hex(24)}"
  let prefix = full.clamped_view(start=0, end=18).to_owned()
  (full, prefix)
}

///|
/// Generate a per-app end-user token (`cercis_u_<hex>`) isolated from platform admin tokens.
pub fn generate_app_user_token() -> String {
  "cercis_u_\{random_hex(24)}"
}

///|
/// Generate a short request trace ID (`req_<12-hex>`).
pub fn generate_request_id(prefix? : String = "req") -> String {
  "\{prefix}_\{random_hex(6)}"
}

///|
/// Generate `(device_code, user_code)` pair for browser-authorized `cercis login`.
pub fn generate_cli_device_codes() -> (String, String) {
  let alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  let dev = "cercis_dev_\{random_hex(18)}"
  let rnd = random_bytes(8)
  let buf = StringBuilder()
  for i = 0; i < 8; i = i + 1 {
    if i == 4 {
      buf.write_char('-')
    }
    let idx = rnd[i].to_int() % alphabet.length()
    buf.write_string(alphabet.clamped_view(start=idx, end=idx + 1).to_owned())
  }
  (dev, buf.to_string())
}

///|
/// Salted PBKDF2-HMAC-SHA256 password hash (`pbkdf2_sha256$<salt_hex>$<dk_hex>`).
pub fn hash_password(password : String) -> Result[String, CercisError] {
  if password.length() < 8 {
    return Err(
      CercisError::bad_request("password must be at least 8 characters"),
    )
  }
  let salt = random_bytes(16)
  let dk = @lib.pbkdf2_hmac_sha256(utf8_bytes(password), salt, 10000, 32)
  Ok("pbkdf2_sha256$\{@lib.bytes_to_hex(salt)}$\{@lib.bytes_to_hex(dk)}")
}

///|
/// Constant-time password verification against a stored PBKDF2 hash.
pub fn verify_password(password : String, stored : String) -> Bool {
  let parts : Array[String] = stored
    .split("$")
    .map(fn(v) { v.to_owned() })
    .collect()
  if parts.length() != 3 || parts[0] != "pbkdf2_sha256" {
    return false
  }
  let salt = @lib.hex_to_bytes(parts[1])
  let expected = @lib.hex_to_bytes(parts[2])
  if salt.length() != 16 || expected.length() != 32 {
    return false
  }
  let actual = @lib.pbkdf2_hmac_sha256(utf8_bytes(password), salt, 10000, 32)
  @lib.bytes_equal(actual, expected)
}

///|
/// Master-key derived sealer and domain-separated token hasher.
pub struct SecretSealer {
  enc_key : Bytes
  mac_key : Bytes
}

pub fn SecretSealer::from_master_secret(
  master : String,
) -> Result[SecretSealer, CercisError] {
  if master.trim().length() < 16 {
    return Err(
      CercisError::bad_request("master secret must be at least 16 characters"),
    )
  }
  let mbytes = utf8_bytes(master)
  let enc_key = @lib.hmac_sha256(
    utf8_bytes("cercis-moonbit/v1/chacha20-poly1305"),
    mbytes,
  )
  let mac_key = @lib.hmac_sha256(
    utf8_bytes("cercis-moonbit/v1/hmac-sha256"),
    mbytes,
  )
  Ok({ enc_key, mac_key })
}

pub fn SecretSealer::seal(self : SecretSealer, plaintext : String) -> String {
  let nonce = random_bytes(12)
  let ct = @lib.chacha20_poly1305_encrypt(
    self.enc_key,
    nonce,
    b"",
    utf8_bytes(plaintext),
  )
  "v1.\{@lib.bytes_to_hex(nonce)}.\{@lib.bytes_to_hex(ct)}"
}

pub fn SecretSealer::open(
  self : SecretSealer,
  envelope : String,
) -> Result[String, CercisError] {
  let parts : Array[String] = envelope
    .split(".")
    .map(fn(v) { v.to_owned() })
    .collect()
  if parts.length() != 3 || parts[0] != "v1" {
    return Err(CercisError::internal("invalid sealed secret format"))
  }
  let nonce = @lib.hex_to_bytes(parts[1])
  let ct = @lib.hex_to_bytes(parts[2])
  match @lib.chacha20_poly1305_decrypt_or(self.enc_key, nonce, b"", ct) {
    Ok(pt) =>
      try {
        Ok(@utf8.decode(pt))
      } catch {
        _ => Err(CercisError::internal("decrypted secret is not valid UTF-8"))
      }
    Err(_) => Err(CercisError::internal("sealed secret authentication failed"))
  }
}

pub fn SecretSealer::hash_api_token(self : SecretSealer, token : String) -> String {
  let msg = utf8_bytes("cercis-api-token:\{token}")
  @lib.bytes_to_hex(@lib.hmac_sha256(self.mac_key, msg))
}

pub fn SecretSealer::hash_app_user_token(
  self : SecretSealer,
  app_id : Int,
  token : String,
) -> String {
  let msg = utf8_bytes("cercis-app-user-token-v1:\{app_id}:\{token}")
  @lib.bytes_to_hex(@lib.hmac_sha256(self.mac_key, msg))
}
