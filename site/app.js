(function () {
  "use strict";

  const KEYWORDS = new Set([
    "def", "mut", "end", "struct", "union", "class", "enum", "interface", "const",
    "if", "elsif", "else", "unless", "while", "for", "in", "match", "when",
    "break", "next", "return", "extern", "import", "and", "or", "not",
    "do", "with_arena", "defer", "fn", "yield"
  ]);
  const CONSTANTS = new Set(["true", "false", "nil", "self"]);
  const MULTI_OPS = [
    "..=", "..", "&.", ".*", "??", "->", "<<", ">>",
    "==", "!=", "<=", ">=", "+=", "-=", "*=", "/=", "&&", "||"
  ];
  const SINGLE_OPS = new Set(["=", "+", "-", "*", "/", "%", "<", ">", "!", "&", "|", "^", "~", "?"]);
  const VARIANT_PREV = new Set(["", "when", "return", "=", ",", "(", "[", "->"]);

  function esc(s) {
    return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  }
  function span(cls, s) { return '<span class="' + cls + '">' + esc(s) + "</span>"; }
  function isIdentStart(c) { return (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c === "_"; }
  function isIdentChar(c) { return isIdentStart(c) || (c >= "0" && c <= "9"); }
  function isDigit(c) { return c >= "0" && c <= "9"; }

  function highlightH(src) {
    let out = "", i = 0, prev = "";
    const n = src.length;
    while (i < n) {
      const c = src[i];
      if (c === "#") {
        let j = i;
        while (j < n && src[j] !== "\n") j++;
        out += span("hl-comment", src.slice(i, j));
        i = j;
        continue;
      }
      if (c === "@" && src[i + 1] === "[") {
        let j = i + 2, d = 1;
        while (j < n && d > 0) { if (src[j] === "[") d++; else if (src[j] === "]") d--; j++; }
        const tok = src.slice(i, j);
        out += span("hl-attr", tok);
        prev = tok;
        i = j;
        continue;
      }
      if (c === "@" && i + 1 < n && ((src[i + 1] >= "a" && src[i + 1] <= "z") || src[i + 1] === "_")) {
        let j = i + 2;
        while (j < n && isIdentChar(src[j])) j++;
        const tok = src.slice(i, j);
        out += span("hl-ivar", tok);
        prev = tok;
        i = j;
        continue;
      }
      if (c === '"') {
        let j = i + 1, seg = i, res = "";
        while (j < n) {
          if (src[j] === "\\") { j += 2; continue; }
          if (src[j] === "#" && src[j + 1] === "{") {
            if (j > seg) res += span("hl-string", src.slice(seg, j));
            res += span("hl-interp-delim", "#{");
            j += 2;
            const start = j;
            let d = 1, inStr = false;
            while (j < n && d > 0) {
              if (inStr) { if (src[j] === "\\") { j += 2; continue; } if (src[j] === '"') inStr = false; j++; continue; }
              if (src[j] === '"') inStr = true;
              else if (src[j] === "{") d++;
              else if (src[j] === "}") { d--; if (d === 0) break; }
              j++;
            }
            res += highlightH(src.slice(start, j));
            if (j < n && src[j] === "}") { res += span("hl-interp-delim", "}"); j++; }
            seg = j;
            continue;
          }
          if (src[j] === '"') { j++; break; }
          j++;
        }
        if (j > seg) res += span("hl-string", src.slice(seg, j));
        out += res;
        prev = '"';
        i = j;
        continue;
      }
      if (isDigit(c)) {
        let j = i;
        while (j < n && (isDigit(src[j]) || src[j] === "_" || (src[j] === "." && isDigit(src[j + 1])))) j++;
        const tok = src.slice(i, j);
        out += span("hl-number", tok);
        prev = tok;
        i = j;
        continue;
      }
      if (c === "." && src[i + 1] !== "." && i + 1 < n && src[i + 1] >= "a" && src[i + 1] <= "z" && VARIANT_PREV.has(prev)) {
        let j = i + 1;
        while (j < n && isIdentChar(src[j])) j++;
        const tok = src.slice(i, j);
        out += span("hl-variant", tok);
        prev = tok;
        i = j;
        continue;
      }
      if (isIdentStart(c)) {
        let j = i + 1;
        while (j < n && isIdentChar(src[j])) j++;
        const w = src.slice(i, j);
        if (prev === "def") out += span("hl-func", w);
        else if (KEYWORDS.has(w)) out += span("hl-keyword", w);
        else if (CONSTANTS.has(w)) out += span("hl-const", w);
        else if (w[0] >= "A" && w[0] <= "Z") out += span("hl-type", w);
        else out += esc(w);
        prev = w;
        i = j;
        continue;
      }
      const multi = MULTI_OPS.find(function (op) { return src.startsWith(op, i); });
      if (multi) { out += span("hl-op", multi); prev = multi; i += multi.length; continue; }
      if (SINGLE_OPS.has(c)) { out += span("hl-op", c); prev = c; i++; continue; }
      if (c === "\n") prev = "";
      else if (c !== " " && c !== "\t" && c !== "\r") prev = c;
      out += esc(c);
      i++;
    }
    return out;
  }

  function copyWithFlash(btn, text) {
    const label = btn.textContent;
    const done = function () {
      btn.classList.add("is-copied");
      btn.textContent = "Copied";
      setTimeout(function () { btn.classList.remove("is-copied"); btn.textContent = label; }, 1400);
    };
    if (navigator.clipboard && window.isSecureContext) {
      navigator.clipboard.writeText(text).then(done);
    } else {
      const ta = document.createElement("textarea");
      ta.value = text;
      ta.style.position = "fixed";
      ta.style.opacity = "0";
      document.body.appendChild(ta);
      ta.select();
      try { document.execCommand("copy"); done(); } finally { document.body.removeChild(ta); }
    }
  }

  const SAMPLES = {
    vec2: {
      cmd: "$ hlc run vec2.hln",
      out: "pos=(4, 3) len2=25 sum=15",
      code:
`struct Vec2
  x: F64
  y: F64

  @[nogc]
  def +(other: Vec2) -> Vec2
    Vec2.new(@x + other.x, @y + other.y)
  end

  @[nogc]
  def length_sq() -> F64
    @x * @x + @y * @y
  end
end

def main() -> I32
  pos = Vec2.new(3.0, 4.0) + Vec2.new(1.0, -1.0)
  total = 0
  for i in 1..=5
    total += i
  end
  puts("pos=(#{pos.x}, #{pos.y}) len2=#{pos.length_sq} sum=#{total}")
  0
end`
    },
    nil: {
      cmd: "$ hlc run nil.hln",
      out: "kept=false\nparsed=42",
      code:
`import result

def checked_div(a: I64, b: I64) -> Result[I64, String]
  if b == 0
    return Result[I64, String].err("division by zero")
  end
  Result[I64, String].ok(a / b)
end

def pipeline(x: I64, y: I64) -> Result[I64, String]
  q = checked_div(x, y)?
  Result[I64, String].ok(q * 2)
end

def main() -> I32
  flag: Bool? = false
  puts("kept=#{flag ?? true}")
  match pipeline(42, 2)
  when .ok(v)
    puts("parsed=#{v}")
  when .err(e)
    puts("err=#{e}")
  end
  0
end`
    },
    ffi: {
      cmd: "$ hlc -c --no-gc --freestanding --symbol-prefix gfx__ --emit-c-header gfx.h mod.hln -o mod.o",
      out: "mod.o (544 B ELF)  |  gfx.h",
      code:
`@[repr(C)]
struct Rgb
  r: U8
  g: U8
  b: U8
end

@[nogc]
def pack_rgb(c: Rgb) -> U32
  c.r.to_u32 | (c.g.to_u32 << 8) | (c.b.to_u32 << 16)
end`
    }
  };

  const INSTALL = {
    source: {
      note: "Bootstraps from C11, runs make test, and installs hlc and tools to ~/.local.",
      code:
`git clone https://github.com/buntatoes/h-lang.git
cd h-lang
make bootstrap
make test
./scripts/install.sh
hlc run examples/hello.hln`
    },
    nollvm: {
      note: "Builds with zero libLLVM and zero libgc.",
      code:
`NO_LLVM=1 ./scripts/bootstrap.sh
./build/bin/hlc --backend c examples/hello.hln -o hello
./build/bin/hlc --emit-c examples/hello.hln -o hello.c`
    },
    pkg: {
      note: "Local path deps stay lockfile-free; remote GitHub/URL archives are SHA-256 locked in h.lock.",
      code:
`hlpkg seed myapp
hlpkg pin owner/router@v0.1.0
hlpkg sync --locked
hlc build && hlc test`
    }
  };

  function setupTabs(selector, attr, onSelect) {
    const tabs = Array.from(document.querySelectorAll(selector));
    tabs.forEach(function (t) {
      t.addEventListener("click", function () {
        const key = t.getAttribute(attr);
        tabs.forEach(function (x) { x.setAttribute("aria-selected", x === t ? "true" : "false"); });
        onSelect(key);
      });
    });
  }

  document.addEventListener("DOMContentLoaded", function () {
    const root = document.documentElement;
    const themeBtn = document.getElementById("theme-toggle");
    if (themeBtn) {
      themeBtn.addEventListener("click", function () {
        const next = root.getAttribute("data-theme") === "light" ? "dark" : "light";
        root.setAttribute("data-theme", next);
        themeBtn.setAttribute("aria-label", next === "dark" ? "Switch to light theme" : "Switch to dark theme");
        try { localStorage.setItem("h-site-theme", next); } catch (_) {}
      });
    }

    const menuBtn = document.getElementById("menu-toggle");
    const nav = document.getElementById("site-nav");
    if (menuBtn && nav) {
      menuBtn.addEventListener("click", function () {
        const open = !nav.classList.contains("is-open");
        nav.classList.toggle("is-open", open);
        menuBtn.setAttribute("aria-expanded", open ? "true" : "false");
      });
      nav.querySelectorAll("a").forEach(function (a) {
        a.addEventListener("click", function () { nav.classList.remove("is-open"); menuBtn.setAttribute("aria-expanded", "false"); });
      });
    }

    let curSample = "vec2";
    const heroCode = document.getElementById("hero-code");
    const heroCmd = document.getElementById("hero-cmd");
    const heroOut = document.getElementById("hero-out");
    const heroCopy = document.getElementById("hero-copy");
    function showSample(k) {
      curSample = k;
      heroCode.innerHTML = highlightH(SAMPLES[k].code);
      heroCmd.textContent = SAMPLES[k].cmd;
      heroOut.textContent = SAMPLES[k].out;
    }
    if (heroCode) {
      setupTabs("#hero-tabs [data-sample]", "data-sample", showSample);
      if (heroCopy) heroCopy.addEventListener("click", function () { copyWithFlash(heroCopy, SAMPLES[curSample].code); });
      showSample("vec2");
    }

    let curInstall = "source";
    const installCode = document.getElementById("install-code");
    const installNote = document.getElementById("install-note");
    const installCopy = document.getElementById("install-copy");
    function showInstall(k) {
      curInstall = k;
      installCode.textContent = INSTALL[k].code;
      installNote.textContent = INSTALL[k].note;
    }
    if (installCode) {
      setupTabs("#install-tabs [data-install]", "data-install", showInstall);
      if (installCopy) installCopy.addEventListener("click", function () { copyWithFlash(installCopy, INSTALL[curInstall].code); });
      showInstall("source");
    }

    const benchCompile = document.getElementById("bench-compile");
    const benchRuntime = document.getElementById("bench-runtime");
    if (benchCompile && benchRuntime) {
      setupTabs("#bench-tabs [data-bench]", "data-bench", function (key) {
        benchCompile.classList.toggle("is-active", key === "compile");
        benchRuntime.classList.toggle("is-active", key === "runtime");
      });
    }

    const dlBtn = document.getElementById("hero-download-btn");
    if (dlBtn) {
      const ua = (navigator.userAgent || "").toLowerCase();
      if (ua.indexOf("win") !== -1) {
        dlBtn.textContent = "Download H for Windows";
        dlBtn.href = "https://github.com/buntatoes/h-lang/releases/download/v0.3.3/h-0.3.3-windows-x86_64.zip";
      } else if (ua.indexOf("linux") !== -1) {
        dlBtn.textContent = "Download H for Linux";
        dlBtn.href = "https://github.com/buntatoes/h-lang/releases/download/v0.3.3/h-0.3.3-linux-x86_64.tar.gz";
      }
    }
  });
})();
