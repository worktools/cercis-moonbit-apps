///|
/// Hosted per-app Account Center UI (`/_cercis/auth/ui`) and friendly browser HTML error pages.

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
    #|  <title>__APP_NAME__ · Cercis 账号中心</title>
    #|  <style>
    #|    body{margin:0;font-family:-apple-system,BlinkMacSystemFont,system-ui,sans-serif;background:#f8fafc;color:#0f172a;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:16px}
    #|    .card{width:100%;max-width:390px;background:#fff;border:1px solid #e2e8f0;border-radius:14px;padding:24px;box-shadow:0 4px 20px rgba(15,23,42,.05)}
    #|    h2{margin:0 0 6px;font-size:20px} .sub{margin:0 0 18px;color:#64748b;font-size:13px}
    #|    input{width:100%;box-sizing:border-box;padding:10px 12px;margin:0 0 10px;border:1px solid #cbd5e1;border-radius:8px;font-size:14px}
    #|    button{width:100%;padding:10px 14px;border:none;border-radius:8px;background:#2563eb;color:#fff;font-size:14px;font-weight:600;cursor:pointer;margin-top:6px}
    #|    button.sec{background:#f1f5f9;color:#0f172a} button.danger{background:#fef2f2;color:#b91c1c;border:1px solid #fecaca}
    #|    .err{color:#b91c1c;font-size:13px;min-height:18px;margin-top:8px}
    #|    .badge{display:inline-block;padding:2px 8px;border-radius:999px;background:#eff6ff;color:#1d4ed8;font-size:12px;font-weight:600}
    #|  </style>
    #|</head>
    #|<body>
    #|  <div class="card">
    #|    <h2>__APP_NAME__</h2>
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
    .replace_all(old="__APP_NAME__", new=app_name)
    .replace_all(old="__SLUG__", new=slug)
    .replace_all(old="__SIGNUP_BTN__", new=signup_btn)
}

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
    #|  <title>__TITLE__ · Cercis Apps</title>
    #|  <style>
    #|    body{margin:0;font-family:-apple-system,BlinkMacSystemFont,system-ui,sans-serif;background:#f8fafc;color:#0f172a;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:16px}
    #|    .card{max-width:480px;width:100%;background:#fff;border:1px solid #e2e8f0;border-radius:14px;padding:24px}
    #|    code{background:#f1f5f9;padding:3px 6px;border-radius:6px;font-size:12.5px}
    #|    a{color:#2563eb;text-decoration:none;font-weight:600}
    #|  </style>
    #|</head>
    #|<body>
    #|  <div class="card">
    #|    <h2>__TITLE__</h2>
    #|    <p>__DETAIL__</p>
    #|    <p>Request ID: <code>__REQ_ID__</code></p>
    #|    <p>排障命令：<code>cercis logs __SLUG__ --request-id __REQ_ID__</code></p>
    #|    <p><a href="__CONSOLE_URL__">前往 Cercis 管理控制台 →</a></p>
    #|  </div>
    #|</body>
    #|</html>
  tpl
    .replace_all(old="__TITLE__", new=title)
    .replace_all(old="__DETAIL__", new=detail)
    .replace_all(old="__REQ_ID__", new=request_id)
    .replace_all(old="__SLUG__", new=slug)
    .replace_all(old="__CONSOLE_URL__", new=console_url)
}
