///|
/// Hosted per-app Account Center UI (`/_cercis/auth/ui`) and friendly browser HTML error pages.
/// Styled with the Cercis MoonBit brand palette (Coral Red `#F44E5C`, Calcit Blue `#7B8CFF`,
/// AI Star Gold `#FACC15`, airy `#F8FAFD` surface) and inline rabbit-ear `M` vector emblem.

///|
const MOONBIT_LOGO_SVG : String = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"50 8 464 464\" width=\"32\" height=\"32\" aria-hidden=\"true\"><path d=\"M 70 440 C 120 310, 196 160, 290 52 C 300 42, 318 48, 316 62 L 300 440 L 236 350 L 70 440 Z\" fill=\"#F44E5C\"/><path d=\"M 300 440 C 336 350, 386 254, 440 186 C 448 176, 464 182, 462 196 L 452 440 L 400 384 L 300 440 Z\" fill=\"#7B8CFF\"/><path d=\"M 448 40 C 458 82, 458 82, 500 92 C 458 102, 458 102, 448 144 C 438 102, 438 102, 396 92 C 438 82, 438 82, 448 40 Z\" transform=\"rotate(10 448 92)\" fill=\"#FACC15\"/></svg>"

///|
const MOONBIT_FAVICON_DATA : String = "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='44 4 470 470'%3E%3Cpath d='M62 442C112 310 190 158 286 48C298 36 322 44 320 62L306 442L238 356Z' fill='%23F44E5C'/%3E%3Cpath d='M296 442C332 348 382 250 438 180C448 168 470 176 468 194L458 442L402 384Z' fill='%237B8CFF'/%3E%3Cpath d='M452 24C466 72 466 72 514 86C466 100 466 100 452 148C438 100 438 100 390 86C438 72 438 72 452 24Z' fill='%23FACC15'/%3E%3C/svg%3E"

///|
pub fn render_hosted_auth_ui(
  app_name : String,
  slug : String,
  allow_signup : Bool,
) -> String {
  let signup_btn = if allow_signup {
    "<button type=\"button\" id=\"toggle\" class=\"sec\">切换到注册</button>"
  } else {
    ""
  }
  let html =
    #|<!doctype html>
    #|<html lang="zh-CN">
    #|<head>
    #|  <meta charset="utf-8" />
    #|  <meta name="viewport" content="width=device-width, initial-scale=1" />
    #|  <meta name="theme-color" content="#F44E5C" />
    #|  <link rel="icon" href="__FAVICON__" type="image/svg+xml" />
    #|  <title>__APP_NAME__ · Cercis 账号中心</title>
    #|  <style>
    #|    :root{--bg:#f8fafd;--card:#fff;--border:#e4eaf3;--ink:#0f172a;--muted:#64748b;--coral:#f44e5c;--coral-hover:#e13b4b;--blue:#7b8cff;--blue-ink:#4f46e5;--blue-soft:#eef2ff}
    #|    *{box-sizing:border-box}
    #|    body{margin:0;font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;background:radial-gradient(circle at 88% 8%,rgba(123,140,255,.12),transparent 36%),radial-gradient(circle at 12% 92%,rgba(244,78,92,.10),transparent 36%),var(--bg);color:var(--ink);display:flex;min-height:100vh;align-items:center;justify-content:center;padding:16px}
    #|    .card{width:100%;max-width:400px;background:var(--card);border:1px solid var(--border);border-radius:18px;padding:26px;box-shadow:0 8px 30px rgba(15,23,42,.06);position:relative;overflow:hidden}
    #|    .card::before{content:"";position:absolute;top:0;left:0;right:0;height:3px;background:linear-gradient(90deg,var(--coral),var(--blue))}
    #|    .brand{display:flex;align-items:center;gap:12px;margin-bottom:8px}
    #|    .brand svg{flex:none}
    #|    h2{margin:0;font-size:20px;letter-spacing:-0.01em}
    #|    .sub{margin:0 0 18px;color:var(--muted);font-size:13px}
    #|    input{width:100%;padding:10px 12px;margin:0 0 10px;border:1px solid #cbd5e1;border-radius:10px;font-size:14px;outline:none;transition:border-color .15s,box-shadow .15s}
    #|    input:focus{border-color:var(--blue);box-shadow:0 0 0 3px rgba(123,140,255,.2)}
    #|    button{width:100%;padding:10px 14px;border:none;border-radius:10px;background:var(--coral);color:#fff;font-size:14px;font-weight:600;cursor:pointer;margin-top:6px;transition:background .15s}
    #|    button:hover{background:var(--coral-hover)}
    #|    button.sec{background:#f1f5f9;color:var(--ink)} button.sec:hover{background:#e2e8f0}
    #|    button.danger{background:#fff1f2;color:#be123c;border:1px solid #fecdd3} button.danger:hover{background:#ffe4e6}
    #|    .err{color:#be123c;font-size:13px;min-height:18px;margin-top:8px}
    #|    .badge{display:inline-block;padding:3px 10px;border-radius:999px;background:var(--blue-soft);color:var(--blue-ink);font-size:12px;font-weight:600}
    #|  </style>
    #|</head>
    #|<body>
    #|  <div class="card">
    #|    <div class="brand">__LOGO__<h2>__APP_NAME__</h2></div>
    #|    <p class="sub">由 Cercis MoonBit 应用独立鉴权（/__SLUG__）托管</p>
    #|    <div id="logged-in" style="display:none">
    #|      <p>当前登录：<span id="cur-user" class="badge"></span></p>
    #|      <form id="pw-form" style="margin:12px 0">
    #|        <input id="old-pw" type="password" placeholder="当前密码" required />
    #|        <input id="new-pw" type="password" placeholder="新密码（至少 8 位）" required />
    #|        <button type="submit" class="sec">修改密码</button>
    #|        <div id="pw-msg" class="err"></div>
    #|      </form>
    #|      <button type="button" onclick="location.replace('/')">返回应用首页</button>
    #|      <button type="button" id="logout-btn" class="danger">退出登录</button>
    #|    </div>
    #|    <form id="f">
    #|      <input id="u" placeholder="用户名" autocomplete="username" required />
    #|      <input id="e" placeholder="邮箱（可选）" type="email" style="display:none" />
    #|      <input id="p" placeholder="密码（至少 8 位）" type="password" autocomplete="current-password" required />
    #|      <button type="submit" id="submit">登录</button>
    #|      __SIGNUP_BTN__
    #|      <div class="err" id="err"></div>
    #|    </form>
    #|  </div>
    #|  <script>
    #|    const tok = localStorage.getItem("cercis_app_token");
    #|    if (tok) {
    #|      fetch("/_cercis/auth/me", { headers: { Authorization: "Bearer " + tok } })
    #|        .then(r => r.json()).then(d => {
    #|          if (d && d.ok && d.user) {
    #|            document.getElementById("logged-in").style.display = "block";
    #|            document.getElementById("f").style.display = "none";
    #|            document.getElementById("cur-user").textContent = d.user.username + " (" + d.user.role + ")";
    #|          }
    #|        }).catch(() => {});
    #|    }
    #|    document.getElementById("pw-form").onsubmit = async (ev) => {
    #|      ev.preventDefault();
    #|      const r = await fetch("/_cercis/auth/change-password", {
    #|        method: "POST",
    #|        headers: { "content-type": "application/json", Authorization: "Bearer " + localStorage.getItem("cercis_app_token") },
    #|        body: JSON.stringify({ current_password: document.getElementById("old-pw").value, new_password: document.getElementById("new-pw").value })
    #|      }).then(x => x.json());
    #|      document.getElementById("pw-msg").textContent = r.ok ? "密码已更新" : ((r.error && r.error.message) || "修改失败");
    #|    };
    #|    document.getElementById("logout-btn").onclick = async () => {
    #|      await fetch("/_cercis/auth/logout", { method: "POST", headers: { Authorization: "Bearer " + localStorage.getItem("cercis_app_token") } }).catch(() => {});
    #|      localStorage.removeItem("cercis_app_token");
    #|      location.reload();
    #|    };
    #|    let mode = "login";
    #|    const toggle = document.getElementById("toggle");
    #|    if (toggle) toggle.onclick = () => {
    #|      mode = mode === "login" ? "register" : "login";
    #|      document.getElementById("e").style.display = mode === "register" ? "block" : "none";
    #|      document.getElementById("submit").textContent = mode === "register" ? "注册并登录" : "登录";
    #|      toggle.textContent = mode === "register" ? "返回登录" : "切换到注册";
    #|    };
    #|    document.getElementById("f").onsubmit = async (ev) => {
    #|      ev.preventDefault();
    #|      const body = { username: document.getElementById("u").value, password: document.getElementById("p").value };
    #|      if (mode === "register") body.email = document.getElementById("e").value;
    #|      const d = await fetch("/_cercis/auth/" + mode, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) }).then(r => r.json());
    #|      if (!d.ok) { document.getElementById("err").textContent = (d.error && d.error.message) || "操作失败"; return; }
    #|      localStorage.setItem("cercis_app_token", d.token);
    #|      const next = new URLSearchParams(location.search).get("next") || "/";
    #|      location.replace(next.startsWith("/") ? next : "/");
    #|    };
    #|  </script>
    #|</body>
    #|</html>
  html
  .replace_all(old="__FAVICON__", new=MOONBIT_FAVICON_DATA)
  .replace_all(old="__LOGO__", new=MOONBIT_LOGO_SVG)
  .replace_all(old="__APP_NAME__", new=app_name)
  .replace_all(old="__SLUG__", new=slug)
  .replace_all(old="__SIGNUP_BTN__", new=signup_btn)
}

///|
pub fn render_html_error_page(
  title : String,
  slug : String,
  request_id : String,
  detail : String,
  console_url : String,
) -> String {
  let tpl =
    #|<!doctype html>
    #|<html lang="zh-CN">
    #|<head>
    #|  <meta charset="utf-8" />
    #|  <meta name="viewport" content="width=device-width, initial-scale=1" />
    #|  <meta name="theme-color" content="#F44E5C" />
    #|  <link rel="icon" href="__FAVICON__" type="image/svg+xml" />
    #|  <title>__TITLE__ · Cercis MoonBit Apps</title>
    #|  <style>
    #|    body{margin:0;font-family:-apple-system,BlinkMacSystemFont,system-ui,sans-serif;background:radial-gradient(circle at 88% 8%,rgba(123,140,255,.12),transparent 36%),#f8fafd;color:#0f172a;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:16px}
    #|    .card{max-width:480px;width:100%;background:#fff;border:1px solid #e4eaf3;border-radius:18px;padding:26px;box-shadow:0 8px 30px rgba(15,23,42,.06);position:relative;overflow:hidden}
    #|    .card::before{content:"";position:absolute;top:0;left:0;right:0;height:3px;background:linear-gradient(90deg,#f44e5c,#7b8cff)}
    #|    .brand{display:flex;align-items:center;gap:12px;margin-bottom:10px}
    #|    h2{margin:0;font-size:20px}
    #|    p{margin:0 0 12px;color:#475569;font-size:14px;line-height:1.55}
    #|    code{background:#eef2ff;color:#4f46e5;padding:3px 7px;border-radius:6px;font-size:12.5px}
    #|    a.cta{display:inline-block;margin-top:6px;padding:9px 16px;border-radius:10px;background:#f44e5c;color:#fff;text-decoration:none;font-weight:600;font-size:14px}
    #|    a.cta:hover{background:#e13b4b}
    #|  </style>
    #|</head>
    #|<body>
    #|  <div class="card">
    #|    <div class="brand">__LOGO__<h2>__TITLE__</h2></div>
    #|    <p>__DETAIL__</p>
    #|    <p>Request ID: <code>__REQ_ID__</code></p>
    #|    <p>排障命令：<code>cercis logs __SLUG__ --request-id __REQ_ID__</code></p>
    #|    <p><a class="cta" href="__CONSOLE_URL__">前往 Cercis 管理控制台 →</a></p>
    #|  </div>
    #|</body>
    #|</html>
  tpl
  .replace_all(old="__FAVICON__", new=MOONBIT_FAVICON_DATA)
  .replace_all(old="__LOGO__", new=MOONBIT_LOGO_SVG)
  .replace_all(old="__TITLE__", new=title)
  .replace_all(old="__DETAIL__", new=detail)
  .replace_all(old="__REQ_ID__", new=request_id)
  .replace_all(old="__SLUG__", new=slug)
  .replace_all(old="__CONSOLE_URL__", new=console_url)
}
