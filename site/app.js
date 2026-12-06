/* H Programming Language Interactive Site */
(function () {
  "use strict";

  const REPO_URL = "https://github.com/buntatoes/h-lang";

  const KEYWORDS = new Set([
    "def", "mut", "end", "struct", "union", "class", "enum", "interface", "const",
    "if", "elsif", "else", "unless", "while", "for", "in", "match", "when",
    "break", "next", "return", "extern", "import", "as", "and", "or", "not",
    "do", "with_arena", "defer", "fn", "yield"
  ]);

  const CONSTANTS = new Set(["true", "false", "nil", "self"]);

  const MULTI_OPS = [
    "..=", "..", "&.", ".*", "??", "->", "<<", ">>",
    "==", "!=", "<=", ">=", "+=", "-=", "*=", "/=", "&&", "||"
  ];

  const SINGLE_OPS = new Set([
    "=", "+", "-", "*", "/", "%", "<", ">", "!", "&", "|", "^", "~", "?"
  ]);

  const VARIANT_PREV_TOKENS = new Set([
    "", "when", "return", "=", ",", "(", "[", "->"
  ]);

  function escapeHtml(text) {
    return String(text)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function wrap(cls, text) {
    return '<span class="' + cls + '">' + escapeHtml(text) + "</span>";
  }

  function isIdentStart(ch) {
    return (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || ch === "_";
  }

  function isIdentChar(ch) {
    return isIdentStart(ch) || (ch >= "0" && ch <= "9");
  }

  function isDigit(ch) {
    return ch >= "0" && ch <= "9";
  }

  function isHexDigit(ch) {
    return isDigit(ch) || (ch >= "a" && ch <= "f") || (ch >= "A" && ch <= "F");
  }

  function highlightH(src) {
    let out = "";
    let i = 0;
    const n = src.length;
    let prevToken = "";

    while (i < n) {
      const ch = src[i];

      if (ch === "#") {
        let j = i;
        while (j < n && src[j] !== "\n") j++;
        out += wrap("hl-comment", src.slice(i, j));
        i = j;
        continue;
      }

      if (ch === "@") {
        if (src[i + 1] === "[") {
          let j = i + 2;
          let depth = 1;
          while (j < n && depth > 0) {
            if (src[j] === "[") depth++;
            else if (src[j] === "]") depth--;
            j++;
          }
          const tok = src.slice(i, j);
          out += wrap("hl-attr", tok);
          prevToken = tok;
          i = j;
          continue;
        }
        if (i + 1 < n && ((src[i + 1] >= "a" && src[i + 1] <= "z") || src[i + 1] === "_")) {
          let j = i + 2;
          while (j < n && isIdentChar(src[j])) j++;
          const tok = src.slice(i, j);
          out += wrap("hl-ivar", tok);
          prevToken = tok;
          i = j;
          continue;
        }
      }

      if (ch === '"') {
        let j = i + 1;
        let segStart = i;
        let result = "";
        while (j < n) {
          if (src[j] === "\\") {
            j += 2;
            continue;
          }
          if (src[j] === "#" && src[j + 1] === "{") {
            if (j > segStart) result += wrap("hl-string", src.slice(segStart, j));
            result += wrap("hl-interp-delim", "#{");
            j += 2;
            const exprStart = j;
            let depth = 1;
            let inSubStr = false;
            while (j < n && depth > 0) {
              if (inSubStr) {
                if (src[j] === "\\") { j += 2; continue; }
                if (src[j] === '"') inSubStr = false;
                j++;
                continue;
              }
              if (src[j] === '"') inSubStr = true;
              else if (src[j] === "{") depth++;
              else if (src[j] === "}") {
                depth--;
                if (depth === 0) break;
              }
              j++;
            }
            result += highlightH(src.slice(exprStart, j));
            if (j < n && src[j] === "}") {
              result += wrap("hl-interp-delim", "}");
              j++;
            }
            segStart = j;
            continue;
          }
          if (src[j] === '"') {
            j++;
            break;
          }
          j++;
        }
        if (j > segStart) result += wrap("hl-string", src.slice(segStart, j));
        out += result;
        prevToken = '"';
        i = j;
        continue;
      }

      if (ch === "'") {
        let j = i + 1;
        while (j < n) {
          if (src[j] === "\\") { j += 2; continue; }
          if (src[j] === "'") { j++; break; }
          j++;
        }
        const tok = src.slice(i, j);
        out += wrap("hl-string", tok);
        prevToken = tok;
        i = j;
        continue;
      }

      if (isDigit(ch)) {
        let j = i;
        if (ch === "0" && (src[i + 1] === "x" || src[i + 1] === "X")) {
          j += 2;
          while (j < n && (isHexDigit(src[j]) || src[j] === "_")) j++;
        } else {
          while (j < n && (isDigit(src[j]) || src[j] === "_")) j++;
          if (src[j] === "." && isDigit(src[j + 1])) {
            j++;
            while (j < n && (isDigit(src[j]) || src[j] === "_")) j++;
          }
        }
        const tok = src.slice(i, j);
        out += wrap("hl-number", tok);
        prevToken = tok;
        i = j;
        continue;
      }

      if (
        ch === "." &&
        src[i + 1] !== "." &&
        i + 1 < n &&
        src[i + 1] >= "a" &&
        src[i + 1] <= "z" &&
        VARIANT_PREV_TOKENS.has(prevToken)
      ) {
        let j = i + 1;
        while (j < n && isIdentChar(src[j])) j++;
        const tok = src.slice(i, j);
        out += wrap("hl-variant", tok);
        prevToken = tok;
        i = j;
        continue;
      }

      if (isIdentStart(ch)) {
        let j = i + 1;
        while (j < n && isIdentChar(src[j])) j++;
        const word = src.slice(i, j);
        if (prevToken === "def") {
          out += wrap("hl-func", word);
        } else if (KEYWORDS.has(word)) {
          out += wrap("hl-keyword", word);
        } else if (CONSTANTS.has(word)) {
          out += wrap("hl-const", word);
        } else if (word[0] >= "A" && word[0] <= "Z") {
          out += wrap("hl-type", word);
        } else {
          out += escapeHtml(word);
        }
        prevToken = word;
        i = j;
        continue;
      }

      let matchedOp = "";
      for (let k = 0; k < MULTI_OPS.length; k++) {
        if (src.startsWith(MULTI_OPS[k], i)) {
          matchedOp = MULTI_OPS[k];
          break;
        }
      }
      if (matchedOp) {
        out += wrap("hl-op", matchedOp);
        prevToken = matchedOp;
        i += matchedOp.length;
        continue;
      }

      if (SINGLE_OPS.has(ch)) {
        out += wrap("hl-op", ch);
        prevToken = ch;
        i++;
        continue;
      }

      if (ch === "\n") prevToken = "";
      else if (ch !== " " && ch !== "\t" && ch !== "\r") prevToken = ch;
      out += escapeHtml(ch);
      i++;
    }
    return out;
  }

  function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      return navigator.clipboard.writeText(text);
    }
    return new Promise(function (resolve, reject) {
      const area = document.createElement("textarea");
      area.value = text;
      area.setAttribute("readonly", "");
      area.style.position = "fixed";
      area.style.opacity = "0";
      document.body.appendChild(area);
      area.select();
      try {
        document.execCommand("copy");
        resolve();
      } catch (err) {
        reject(err);
      } finally {
        document.body.removeChild(area);
      }
    });
  }

  function flashCopyButton(btn, label) {
    const labelEl = btn.querySelector(".copy-label") || btn;
    const prev = label || "Copy";
    btn.classList.add("is-copied");
    labelEl.textContent = "Copied";
    setTimeout(function () {
      btn.classList.remove("is-copied");
      labelEl.textContent = prev;
    }, 1600);
  }

  /* ---------- 1. HERO SAMPLES ---------- */
  const HERO_SAMPLES = {
    vec2: {
      file: "vec2.hln",
      cmd: "$ hlc run vec2.hln",
      out: "pos=(4, 3) len2=25 sum=15",
      note: "Unboxed value structs, @[nogc] operator overloading, and zero-allocation range loops.",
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
      file: "nil.hln",
      cmd: "$ hlc run nil.hln",
      out: "kept=false\nparsed=42",
      note: "Compile-time nil safety: ?? checks only nil, and postfix ? propagates Result[T, E] errors with defer cleanup.",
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
    http: {
      file: "sse.hln",
      cmd: "$ hlc run sse.hln",
      out: "GET /index.html -> 200 (Cache-Control: no-store)\nSSE event -> data: {\"pct\":100}",
      note: "Embed.bytes bakes read-only files into .rodata at compile time; HttpConn streams Server-Sent Events on worker threads.",
      code:
`import http
import map

def handle_conn(conn: HttpConn) -> Void
  defer conn.close()
  match conn.read_request()
  when .ok(req)
    if req.path == "/events"
      _ = conn.start_sse()
      _ = conn.send_sse_event("{\"pct\":100}")
      return
    end
    asset = Embed.bytes("fixtures/embed_sample.txt")
    resp = http.ok_bytes("text/plain; charset=utf-8", asset)
    resp.set_header("Cache-Control", "no-store")
    resp.set_header("X-Content-Type-Options", "nosniff")
    _ = conn.write_response(resp)
  when .err(_)
  end
end`
    },
    arena: {
      file: "bin.hln",
      cmd: "$ hlc run bin.hln",
      out: "magic=0x47505421 lba=2048",
      note: "@[nogc] scoped arenas, manual Heap.alloc_slice buffers, and endian-safe std/binary decoding.",
      code:
`import binary

@[nogc]
def decode_header() -> U64
  with_arena(256) do |scratch|
    buf = scratch.alloc_slice[U8](16)
    binary.put_u32_be(buf, 0, 0x47505421)
    binary.put_u64_le(buf, 8, 2048)
    magic = binary.get_u32_be(buf, 0)
    lba = binary.get_u64_le(buf, 8)
    if magic == 0x47505421
      return lba
    end
  end
  0
end`
    }
  };

  function initHeroShowcase() {
    const codeEl = document.getElementById("hero-code");
    const cmdEl = document.getElementById("hero-cmd");
    const outEl = document.getElementById("hero-out");
    const noteEl = document.getElementById("hero-note");
    const tabs = Array.from(document.querySelectorAll("[data-hero-sample]"));
    const copyBtn = document.getElementById("hero-copy");
    const runBtn = document.getElementById("hero-run");
    if (!codeEl || !tabs.length) return;

    let currentKey = "vec2";

    function render(key) {
      const sample = HERO_SAMPLES[key];
      if (!sample) return;
      currentKey = key;
      tabs.forEach(function (t) {
        t.setAttribute("aria-selected", t.getAttribute("data-hero-sample") === key ? "true" : "false");
      });
      codeEl.innerHTML = highlightH(sample.code);
      if (cmdEl) cmdEl.textContent = sample.cmd;
      if (outEl) outEl.textContent = sample.out;
      if (noteEl) noteEl.textContent = sample.note;
    }

    tabs.forEach(function (tab) {
      tab.addEventListener("click", function () {
        render(tab.getAttribute("data-hero-sample"));
      });
    });

    if (runBtn && outEl) {
      runBtn.addEventListener("click", function () {
        const sample = HERO_SAMPLES[currentKey];
        outEl.classList.add("is-flashing");
        outEl.textContent = "compiling " + sample.file + "...";
        setTimeout(function () {
          outEl.textContent = sample.out + "\n[exit 0]";
          outEl.classList.remove("is-flashing");
        }, 220);
      });
    }

    if (copyBtn) {
      copyBtn.addEventListener("click", function () {
        copyText(HERO_SAMPLES[currentKey].code).then(function () {
          flashCopyButton(copyBtn, "Copy");
        });
      });
    }

    render("vec2");
  }

  /* ---------- 2. INTERACTIVE COMPILER LAB ---------- */
  function initLabTabs() {
    const tabs = Array.from(document.querySelectorAll("[data-lab-tab]"));
    const panels = {
      lexer: document.getElementById("lab-panel-lexer"),
      nil: document.getElementById("lab-panel-nil"),
      nogc: document.getElementById("lab-panel-nogc"),
      abi: document.getElementById("lab-panel-abi")
    };

    function select(key) {
      tabs.forEach(function (t) {
        t.setAttribute("aria-selected", t.getAttribute("data-lab-tab") === key ? "true" : "false");
      });
      Object.keys(panels).forEach(function (k) {
        if (panels[k]) panels[k].hidden = k !== key;
      });
    }

    tabs.forEach(function (t) {
      t.addEventListener("click", function () {
        select(t.getAttribute("data-lab-tab"));
      });
    });

    window.__hSelectLab = select;
  }

  /* Lab 1: Live Lexer & Bracket Disambiguator */
  function tokenizeForLab(src) {
    const toks = [];
    let i = 0;
    while (i < src.length) {
      const ch = src[i];
      if (ch === " " || ch === "\t") { i++; continue; }
      if (isIdentStart(ch)) {
        let j = i + 1;
        while (j < src.length && isIdentChar(src[j])) j++;
        const word = src.slice(i, j);
        if (KEYWORDS.has(word)) toks.push({ raw: word, kind: "KW", cls: "kind-kw" });
        else if (CONSTANTS.has(word)) toks.push({ raw: word, kind: "CONST", cls: "kind-kw" });
        else if (word[0] >= "A" && word[0] <= "Z") toks.push({ raw: word, kind: "TYPE_IDENT", cls: "kind-type" });
        else toks.push({ raw: word, kind: "IDENT", cls: "kind-ident" });
        i = j;
        continue;
      }
      if (isDigit(ch)) {
        let j = i;
        if (ch === "0" && (src[i + 1] === "x" || src[i + 1] === "X")) {
          j += 2;
          while (j < src.length && (isHexDigit(src[j]) || src[j] === "_")) j++;
        } else {
          while (j < src.length && (isDigit(src[j]) || src[j] === "_")) j++;
        }
        toks.push({ raw: src.slice(i, j), kind: "INT_LIT", cls: "kind-index" });
        i = j;
        continue;
      }
      if (ch === '"' || ch === "'") {
        const q = ch;
        let j = i + 1;
        while (j < src.length && src[j] !== q) {
          if (src[j] === "\\") j += 2;
          else j++;
        }
        if (j < src.length) j++;
        toks.push({ raw: src.slice(i, j), kind: q === '"' ? "STR_LIT" : "CHAR_LIT", cls: "kind-array" });
        i = j;
        continue;
      }
      toks.push({ raw: ch, kind: ch === "[" ? "LBRACK" : ch === "]" ? "RBRACK" : "PUNCT", cls: "" });
      i++;
    }

    // Annotate [ with H's single-token lookahead parser rule
    let explanation = "";
    let isErr = false;

    for (let k = 0; k < toks.length; k++) {
      const prev = k > 0 ? toks[k - 1] : null;
      const cur = toks[k];
      const next = k + 1 < toks.length ? toks[k + 1] : null;

      if (prev && prev.raw === "const" && cur.kind === "TYPE_IDENT") {
        cur.kind = "INVALID_CONST";
        cur.cls = "kind-err";
        isErr = true;
        explanation = "Compile error: constants, variables, functions, and fields must start with a lowercase letter or '_'. '" + cur.raw + "' starts with a capital letter, which H reserves strictly for types.";
      }

      if (cur.raw === "[") {
        const isPostfix = prev && (prev.kind === "IDENT" || prev.kind === "TYPE_IDENT" || prev.raw === ")" || prev.raw === "]");
        if (!isPostfix) {
          cur.kind = "ARRAY_LIT [";
          cur.cls = "kind-array";
          explanation = "Primary expression position: '[' begins an Array[T] literal (or StaticArray[T, N] when assigned to a typed binding).";
        } else if (next && next.kind === "TYPE_IDENT") {
          cur.kind = "GENERIC_ARGS [";
          cur.cls = "kind-generic";
          explanation = "Single-token lookahead sees uppercase TYPE_IDENT '" + next.raw + "' immediately after '[' -> parsed unambiguously as generic type arguments" + (prev.kind === "IDENT" ? " (must be followed by '(...)')." : ".");
        } else {
          cur.kind = "INDEX_OP [";
          cur.cls = "kind-index";
          explanation = "Single-token lookahead sees " + (next ? next.kind + " '" + next.raw + "'" : "non-type token") + " after '[' -> parsed unambiguously as element indexing (or overloaded [] lookup).";
        }
      }
    }

    if (!explanation) {
      if (!toks.length) {
        explanation = "Type any H name or expression above to watch the lexer classify tokens.";
      } else if (toks.length === 1 && toks[0].kind === "TYPE_IDENT") {
        explanation = "'" + toks[0].raw + "' starts with an ASCII capital letter -> parsed strictly as a type name (struct, class, enum, interface, or generic parameter).";
      } else if (toks.length === 1 && toks[0].kind === "IDENT") {
        explanation = "'" + toks[0].raw + "' starts with a lowercase letter or '_' -> parsed as a value, variable, constant, function, or method name.";
      } else if (toks[0].raw === "const" && toks[1] && toks[1].kind === "IDENT") {
        explanation = "Valid constant binding: '" + toks[1].raw + "' starts with a lowercase letter, obeying H's lexical rule.";
      } else {
        explanation = "Tokenized " + toks.length + " token(s) with zero grammar ambiguity.";
      }
    }

    return { toks: toks, explanation: explanation, isErr: isErr };
  }

  function initLexerLab() {
    const input = document.getElementById("lexer-input");
    const tokensEl = document.getElementById("lexer-tokens");
    const verdictEl = document.getElementById("lexer-verdict");
    const presets = Array.from(document.querySelectorAll("[data-lexer-preset]"));
    if (!input || !tokensEl || !verdictEl) return;

    function render(val) {
      const res = tokenizeForLab(val);
      if (!res.toks.length) {
        tokensEl.innerHTML = '<span style="color:var(--muted);font-family:var(--mono);font-size:13px;">(empty input)</span>';
      } else {
        tokensEl.innerHTML = res.toks.map(function (t) {
          return '<span class="tok-pill ' + t.cls + '"><span class="tok-raw">' + escapeHtml(t.raw) + '</span><span class="tok-kind">' + escapeHtml(t.kind) + "</span></span>";
        }).join("");
      }
      verdictEl.className = "verdict-box " + (res.isErr ? "is-err" : "is-pass");
      verdictEl.innerHTML = "<strong>" + (res.isErr ? "Rejected by lexer/parser" : "Valid H syntax") + "</strong>" + escapeHtml(res.explanation);
    }

    input.addEventListener("input", function () {
      presets.forEach(function (c) { c.classList.toggle("is-active", c.getAttribute("data-lexer-preset") === input.value); });
      render(input.value);
    });

    presets.forEach(function (chip) {
      chip.addEventListener("click", function () {
        const val = chip.getAttribute("data-lexer-preset");
        input.value = val;
        presets.forEach(function (c) { c.classList.toggle("is-active", c === chip); });
        render(val);
      });
    });

    render(input.value);
  }

  /* Lab 2: Nil & Flow Narrowing */
  function initNilLab() {
    const table = document.getElementById("nil-expr-table");
    const flagBtns = Array.from(document.querySelectorAll("[data-nil-flag]"));
    const userBtns = Array.from(document.querySelectorAll("[data-nil-user]"));
    if (!table) return;

    let flagVal = "nil";
    let userVal = "some";

    function render() {
      const rows = [
        {
          code: "flag ?? true",
          ok: true,
          badge: "=> " + (flagVal === "nil" ? "true" : flagVal),
          explain: flagVal === "false"
            ? "Returns false! ?? only falls back when the left side is nil, never for false."
            : flagVal === "nil"
              ? "Left side is nil, so the fallback true is evaluated and returned as Bool."
              : "Left side is present (true), returned directly as non-nullable Bool."
        },
        {
          code: "if flag ... end",
          ok: false,
          badge: "COMPILE ERROR",
          explain: "error: if condition must have type Bool, got Bool? — even when flag holds true at runtime, H rejects nullable booleans in branches."
        },
        {
          code: "if flag == true ... end",
          ok: true,
          badge: flagVal === "true" ? "branch taken" : "branch skipped",
          explain: "Explicit equality comparison against true produces strict Bool and compiles cleanly."
        },
        {
          code: 'user&.name ?? "guest"',
          ok: true,
          badge: userVal === "some" ? '=> "Ada"' : '=> "guest"',
          explain: userVal === "some"
            ? "Safe navigation &. reads user.name (String?), then ?? unwraps to non-nullable String."
            : "user is nil, so &. short-circuits to nil and ?? supplies \"guest\"."
        },
        {
          code: "if user != nil then user.name",
          ok: true,
          badge: userVal === "some" ? 'narrowed -> "Ada"' : "skipped (nil)",
          explain: "Flow narrowing refines user from User? to non-nullable User inside the branch — direct user.name access requires no unwrap."
        }
      ];

      table.innerHTML = rows.map(function (r) {
        return '<div class="expr-row ' + (r.ok ? "" : "is-err") + '">' +
          '<code class="expr-code">' + highlightH(r.code) + "</code>" +
          '<span class="badge ' + (r.ok ? "badge-pass" : "badge-err") + '">' + escapeHtml(r.badge) + "</span>" +
          '<span class="expr-explain">' + escapeHtml(r.explain) + "</span>" +
          "</div>";
      }).join("");
    }

    flagBtns.forEach(function (b) {
      b.addEventListener("click", function () {
        flagVal = b.getAttribute("data-nil-flag");
        flagBtns.forEach(function (x) { x.setAttribute("aria-pressed", x === b ? "true" : "false"); });
        render();
      });
    });

    userBtns.forEach(function (b) {
      b.addEventListener("click", function () {
        userVal = b.getAttribute("data-nil-user");
        userBtns.forEach(function (x) { x.setAttribute("aria-pressed", x === b ? "true" : "false"); });
        render();
      });
    });

    render();
  }

  /* Lab 3: @[nogc] Allocation Verifier */
  const NOGC_ITEMS = [
    { id: "struct", checked: true, ok: true, code: "p = Vec2.new(v.x + 1.0, v.y)", reason: "Unboxed value struct on the stack/registers (0 heap allocations)." },
    { id: "arena", checked: true, ok: true, code: "with_arena(256) do |a| _ = a.alloc_slice[U8](32) end", reason: "Scoped bump arena backed by malloc/free, freed automatically on scope exit." },
    { id: "heap", checked: false, ok: true, code: "sl = Heap.alloc_slice[U8](64); defer Heap.free_slice(sl)", reason: "Manual calloc/free off the GC heap — legal in @[nogc]." },
    { id: "embed", checked: true, ok: true, code: 'logo = Embed.bytes("logo.png")', reason: "Compile-time private .rodata slice — zero runtime allocation." },
    { id: "extern", checked: false, ok: true, code: 'c_puts("ok")  # extern "C"', reason: 'extern "C" calls are allowed inside @[nogc] (H checks H code, not C internals).' },
    { id: "interp", checked: true, ok: false, code: 'msg = "x=#{v.x}"', reason: "error: string interpolation allocates via hl_gc_alloc_atomic inside @[nogc]" },
    { id: "class", checked: false, ok: false, code: 'u = Player.new("Ada", 10)', reason: "error: class instantiation allocates via hl_gc_alloc inside @[nogc]" },
    { id: "arr", checked: false, ok: false, code: "xs = [1, 2, 3]", reason: "error: heap Array[I64] literal allocates GC memory inside @[nogc] (use StaticArray[I64, 3])" }
  ];

  function initNogcLab() {
    const checksEl = document.getElementById("nogc-checks");
    const previewEl = document.getElementById("nogc-preview");
    const diagEl = document.getElementById("nogc-diag");
    if (!checksEl || !previewEl || !diagEl) return;

    function render() {
      checksEl.innerHTML = NOGC_ITEMS.map(function (it, idx) {
        return '<label class="nogc-toggle ' + (it.checked ? "is-checked " + (it.ok ? "is-ok" : "is-bad") : "") + '">' +
          '<span class="nogc-toggle-main"><input type="checkbox" data-nogc-idx="' + idx + '"' + (it.checked ? " checked" : "") + '>' +
          "<code>" + escapeHtml(it.code) + "</code></span>" +
          '<span class="badge ' + (it.ok ? "badge-pass" : "badge-err") + '">' + (it.ok ? "@[nogc] ok" : "GC alloc") + "</span>" +
          "</label>";
      }).join("");

      checksEl.querySelectorAll("input[data-nogc-idx]").forEach(function (cb) {
        cb.addEventListener("change", function () {
          const i = Number(cb.getAttribute("data-nogc-idx"));
          NOGC_ITEMS[i].checked = cb.checked;
          render();
        });
      });

      const lines = [
        { text: "@[nogc]", err: false },
        { text: "def process(v: Vec2) -> I64", err: false }
      ];
      const errors = [];

      NOGC_ITEMS.forEach(function (it) {
        if (!it.checked) return;
        const lineNum = lines.length + 1;
        lines.push({ text: "  " + it.code, err: !it.ok });
        if (!it.ok) {
          errors.push("nogc.hln:" + lineNum + ": " + it.reason);
        }
      });

      lines.push({ text: "  0", err: false });
      lines.push({ text: "end", err: false });

      previewEl.innerHTML = lines.map(function (ln, idx) {
        const num = String(idx + 1).padStart(2, " ");
        return '<span class="code-line' + (ln.err ? " is-error-line" : "") + '">' +
          '<span style="color:var(--tok-comment);user-select:none;margin-right:10px;">' + num + "</span>" +
          highlightH(ln.text) + "</span>";
      }).join("");

      if (!errors.length) {
        diagEl.innerHTML = '<div class="diag-ok">&#10003; hlc typecheck: 0 errors — function verified @[nogc].</div>';
      } else {
        diagEl.innerHTML = '<div class="diag-err">' + errors.map(escapeHtml).join("<br>") +
          "<br><br>compilation aborted (" + errors.length + " @[nogc] violation" + (errors.length === 1 ? "" : "s") + ").</div>";
      }
    }

    render();
  }

  /* Lab 4: LLVM ABI & Memory Layout Inspector */
  const ABI_TYPES = [
    {
      name: "String",
      llvm: "{ ptr, i64 }",
      size: "16 bytes",
      storage: "Value (2 regs); ptr -> .rodata or hl_gc_alloc_atomic(len+1)",
      nogc: "Literals & Embed.str: yes; + / interp: no",
      npo: "No (String? is { i1, { ptr, i64 } })",
      fields: [
        { label: "ptr: Ptr[U8]", bytes: "bytes 0..7 (8B)", flex: 8, cls: "seg-ptr" },
        { label: "len: Usize", bytes: "bytes 8..15 (8B)", flex: 8, cls: "seg-num" }
      ],
      note: "Base-pointer invariant: String.ptr always points to byte 0 of a NUL-terminated buffer while carrying exact length (embedded 0x00 bytes are preserved)."
    },
    {
      name: "Slice[U8]",
      llvm: "{ ptr, i64 }",
      size: "16 bytes",
      storage: "Non-owning view (stack / regs)",
      nogc: "Yes (zero allocation)",
      npo: "No (Slice[U8]? is { i1, { ptr, i64 } })",
      fields: [
        { label: "ptr: Ptr[U8]", bytes: "bytes 0..7 (8B)", flex: 8, cls: "seg-ptr" },
        { label: "len: Usize", bytes: "bytes 8..15 (8B)", flex: 8, cls: "seg-num" }
      ],
      note: "Used for zero-copy substrings, arena.alloc_slice, Heap.alloc_slice, Embed.bytes, and chunked File/TCP I/O. Indexed accesses are bounds-checked."
    },
    {
      name: "Array[T]",
      llvm: "ptr",
      size: "8 bytes (header: 24B on GC heap)",
      storage: "Pointer to GC-managed HlArray { data, len, cap }",
      nogc: "Read/len/pop: yes; new/push: no",
      npo: "Yes (Array[T]? is 8-byte nullable ptr)",
      fields: [
        { label: "HlArray*", bytes: "8B ptr -> { data: ptr, len: i64, cap: i64 }", flex: 1, cls: "seg-ptr" }
      ],
      note: "2x geometric growth starting at capacity 4. Because Array[T] is pointer-backed, Array[T]? uses Null-Pointer Optimization with zero tag overhead."
    },
    {
      name: "StaticArray[U8, 32]",
      llvm: "[32 x i8]",
      size: "32 bytes",
      storage: "Inline unboxed value",
      nogc: "Yes",
      npo: "No",
      fields: [
        { label: "elem[0..7]", bytes: "0..7", flex: 1, cls: "seg-num" },
        { label: "elem[8..15]", bytes: "8..15", flex: 1, cls: "seg-num" },
        { label: "elem[16..23]", bytes: "16..23", flex: 1, cls: "seg-num" },
        { label: "elem[24..31]", bytes: "24..31", flex: 1, cls: "seg-num" }
      ],
      note: "Fixed-size value array stored directly on the stack or embedded inline inside structs, with bounds-checked indexing."
    },
    {
      name: "struct Vec2",
      llvm: "%Vec2 = type { double, double }",
      size: "16 bytes",
      storage: "Unboxed value (stack / regs)",
      nogc: "Yes",
      npo: "No",
      fields: [
        { label: "x: F64", bytes: "bytes 0..7 (8B)", flex: 8, cls: "seg-num" },
        { label: "y: F64", bytes: "bytes 8..15 (8B)", flex: 8, cls: "seg-num" }
      ],
      note: "Immutable by default; mut def passes a hidden Ptr[Vec2]. Add @[repr(C)] to guarantee C field order and alignment."
    },
    {
      name: "class Player",
      llvm: "ptr",
      size: "8 bytes (instance on GC heap)",
      storage: "Pointer from hl_gc_alloc(sizeof(%Player))",
      nogc: "Construction: no; field reads: yes",
      npo: "Yes (Player? is 8-byte ptr)",
      fields: [
        { label: "%Player*", bytes: "8B GC reference pointer", flex: 1, cls: "seg-ptr" }
      ],
      note: "Reference semantics: passing a class copies the 8-byte pointer. Methods may mutate @fields directly without mut def."
    },
    {
      name: "Player? (NPO)",
      llvm: "ptr",
      size: "8 bytes",
      storage: "Null-Pointer Optimized (null == nil)",
      nogc: "Yes",
      npo: "Yes (0 tag bytes)",
      fields: [
        { label: "ptr or null", bytes: "8B (icmp ne ptr %v, null)", flex: 1, cls: "seg-ptr" }
      ],
      note: "Applies automatically to Ptr[T]?, Array[T]?, MyClass?, and (@[nogc] Fn)? — zero extra memory over the non-nullable type."
    },
    {
      name: "I64? (Tagged)",
      llvm: "{ i1, i64 }",
      size: "16 bytes (aligned)",
      storage: "Inline tagged optional",
      nogc: "Yes",
      npo: "No (all bit patterns of I64 are valid values)",
      fields: [
        { label: "has_val: i1", bytes: "byte 0 (1B)", flex: 2, cls: "seg-tag" },
        { label: "padding", bytes: "bytes 1..7 (7B)", flex: 5, cls: "seg-pad" },
        { label: "val: I64", bytes: "bytes 8..15 (8B)", flex: 8, cls: "seg-num" }
      ],
      note: "Non-pointer types (I64?, Bool?, F64?, String?, struct?, enum?) carry an explicit i1 presence flag."
    },
    {
      name: "Result[I64, String]",
      llvm: "{ i32, [2 x i64] }",
      size: "24 bytes",
      storage: "Inline tagged union (monomorphized)",
      nogc: "Construction of .ok(I64): yes",
      npo: "No",
      fields: [
        { label: "tag: i32", bytes: "0..3 (4B)", flex: 4, cls: "seg-tag" },
        { label: "pad", bytes: "4..7 (4B)", flex: 4, cls: "seg-pad" },
        { label: "payload[0..1]", bytes: "8..23 (16B max variant)", flex: 16, cls: "seg-num" }
      ],
      note: "Monomorphized as Result__I64__String with zero boxing. Works directly with exhaustive match and postfix ?."
    },
    {
      name: "Fn vs @[nogc] Fn",
      llvm: "{ ptr, ptr } vs ptr",
      size: "16 bytes vs 8 bytes",
      storage: "Fat closure vs raw C function pointer",
      nogc: "@[nogc] Fn: yes; capturing Fn: no",
      npo: "@[nogc] Fn?: yes (8B); Fn?: no",
      fields: [
        { label: "fn_ptr", bytes: "0..7 (8B — only field for @[nogc] Fn)", flex: 8, cls: "seg-ptr" },
        { label: "env_ptr?", bytes: "8..15 (8B — fat closure capture env)", flex: 8, cls: "seg-tag" }
      ],
      note: "Passing a @[nogc] Fn where a general Fn is expected auto-generates a lightweight __hl_raw_thunk wrapper that ignores env_ptr."
    }
  ];

  function initAbiLab() {
    const grid = document.getElementById("abi-types");
    const stage = document.getElementById("abi-stage");
    if (!grid || !stage) return;

    function render(idx) {
      const t = ABI_TYPES[idx];
      grid.querySelectorAll("button").forEach(function (b, i) {
        b.classList.toggle("is-active", i === idx);
      });
      stage.innerHTML =
        '<div class="layout-meta">' +
          "<span>H type: <strong>" + escapeHtml(t.name) + "</strong></span>" +
          "<span>LLVM IR: <strong>" + escapeHtml(t.llvm) + "</strong></span>" +
          "<span>Size: <strong>" + escapeHtml(t.size) + "</strong></span>" +
          "<span>NPO: <strong>" + escapeHtml(t.npo) + "</strong></span>" +
        "</div>" +
        '<div class="byte-bar">' +
          t.fields.map(function (f) {
            return '<div class="byte-cell ' + f.cls + '" style="flex:' + f.flex + '"><strong>' + escapeHtml(f.label) + "</strong><span>" + escapeHtml(f.bytes) + "</span></div>";
          }).join("") +
        "</div>" +
        '<p style="margin:10px 0 6px;font-size:13.5px;color:#f6efe9;">' + escapeHtml(t.note) + "</p>" +
        '<p style="margin:0;font-size:12.5px;color:var(--muted);">Storage: ' + escapeHtml(t.storage) + " &middot; @[nogc]: " + escapeHtml(t.nogc) + "</p>";
    }

    grid.innerHTML = ABI_TYPES.map(function (t, i) {
      return '<button class="chip' + (i === 0 ? " is-active" : "") + '" type="button" data-abi-idx="' + i + '">' + escapeHtml(t.name) + "</button>";
    }).join("");

    grid.querySelectorAll("button").forEach(function (btn) {
      btn.addEventListener("click", function () {
        render(Number(btn.getAttribute("data-abi-idx")));
      });
    });

    render(0);
  }

  /* ---------- 3. INTERACTIVE COMPILER PIPELINE ---------- */
  const PIPE_STAGES = [
    {
      title: "Stage 1 — C11 Cold-Start Seed (LLVM or Zero-LLVM)",
      desc: "On a machine with no existing hlc binary, GCC or Clang compiles bootstrap/hlc_seed.c (with LLVM 19+) or bootstrap/hlc_seed_nollvm.c (NO_LLVM=1, zero libLLVM) together with runtime/hl_runtime.c and runtime/hl_os.c into build/seed/hlc-seed.",
      files: ["bootstrap/hlc_seed.c", "bootstrap/hlc_seed_nollvm.c", "runtime/hl_runtime.c", "runtime/hl_os.c", "scripts/bootstrap.sh"],
      cmd: "make bootstrap                # full LLVM build\nNO_LLVM=1 ./scripts/bootstrap.sh  # zero libLLVM, zero libgc",
      limit: "Limit: --emit-c / --backend c supports only the H subset used to write compiler/ itself (it prints an explicit error on unsupported features like closures or payload enums)."
    },
    {
      title: "Stage 2 — Standalone H Collector & Portable OS Layer",
      desc: "The seed compiles runtime/hl_gc.hln (conservative stop-the-world mark-and-sweep GC in H) and runtime/hl_runtime.hln, then links them with runtime/hl_os.c (or runtime/hl_os_win32.c on Windows) and runtime/hl_hostfxr.c.",
      files: ["runtime/hl_gc.hln", "runtime/hl_runtime.hln", "runtime/hl_runtime.h", "runtime/hl_os.c", "runtime/hl_os_win32.c", "runtime/hl_hostfxr.c"],
      cmd: "hlc-seed -c runtime/hl_gc.hln && hlc-seed -c runtime/hl_runtime.hln\ngcc -r -nostdlib hl_gc.o hl_runtime.o hl_os.o hl_hostfxr.o -o build/lib/libhl_runtime_h.o",
      limit: "Limit: runtime/hl_runtime.hln still calls libc malloc/calloc and links libm/pthread; normal builds link the collector unless --no-gc is passed."
    },
    {
      title: "Stage 3 — Zero-LLVM Frontend & Shared Typechecker",
      desc: "compiler/typecheck.hln enforces types, nil safety, flow narrowing, @[nogc], interfaces, exhaustiveness, and generic instantiation with zero dependency on libLLVM — shared directly by both hlc and hl-lsp.",
      files: ["compiler/lexer.hln", "compiler/parser.hln", "compiler/ast.hln", "compiler/typecheck.hln", "tools/hl_lsp.hln"],
      cmd: "ldd build/bin/hl-lsp  # zero libLLVM, zero libgc",
      limit: "Limit: hl-lsp diagnostics are full multi-module typechecks, while hover, go-to-definition, document symbols, and completions are currently single-file AST lookups."
    },
    {
      title: "Stage 4 — LLVM-C, C, & Zig Backends (x86_64, ARM, COFF)",
      desc: "compiler/codegen.hln lowers the checked AST through LLVM-C (LLVM 19–23) for x86_64, aarch64, armv7a, arm-none-eabi, and i686 with target-aware C ABI struct lowering. Alternatively, --backend c or --backend zig / --emit-zig compile without LLVM.",
      files: ["compiler/codegen.hln", "compiler/zig_emit.hln", "compiler/c_emit.hln", "compiler/llvm_c.hln", "compiler/main.hln"],
      cmd: "hlc -O2 --target aarch64-linux-gnu app.hln -o app_a64\nhlc --no-gc --emit-zig mod.hln -o mod.zig\nhlc --backend zig -c --target aarch64-linux-gnu mod.hln -o mod.o",
      limit: "Limit: codegen.hln can still reject a program after typechecking. --backend zig does not yet support closures or full stdlib GC apps. DWARF -g emits scalar and pointer locals, not composite struct/class debug types yet."
    },
    {
      title: "Stage 5 — Fixed-Point & Snapshot Reproducibility",
      desc: "make bootstrap compiles compiler/ across 3 stages to confirm hlc, hlc2, and hlc3 match byte for byte, confirms hlc --emit-c regenerates bootstrap/hlc_seed.c identically, and NO_LLVM=1 verifies zero-LLVM fixed-point self-hosting against bootstrap/hlc_seed_nollvm.c.",
      files: ["Makefile", "scripts/bootstrap.sh", "scripts/test-all.sh", "scripts/build-win.sh", ".github/workflows/ci.yml"],
      cmd: "make bootstrap && make test\nNO_LLVM=1 ./scripts/bootstrap.sh",
      limit: "Platform scope: developed on Linux x86_64 with LLVM 23 (AArch64 verified via qemu-aarch64; ARM32/Windows ARM64 verified via object emission) and tested on GitHub Actions for linux-x86_64 and windows-x86_64 (MSVC + .NET 10)."
    }
  ];

  function initPipeline() {
    const tabs = Array.from(document.querySelectorAll("[data-pipe]"));
    const detail = document.getElementById("pipe-detail");
    if (!tabs.length || !detail) return;

    function render(idx) {
      const s = PIPE_STAGES[idx];
      tabs.forEach(function (t, i) {
        t.setAttribute("aria-selected", i === idx ? "true" : "false");
      });
      detail.innerHTML =
        "<div>" +
          "<h3>" + escapeHtml(s.title) + "</h3>" +
          '<p style="color:var(--muted);margin:8px 0 0;font-size:14.5px;">' + escapeHtml(s.desc) + "</p>" +
          '<div class="pipe-files">' + s.files.map(function (f) { return '<span class="file-pill">' + escapeHtml(f) + "</span>"; }).join("") + "</div>" +
          '<div class="pipe-limit">' + escapeHtml(s.limit) + "</div>" +
        "</div>" +
        '<div><p class="eyebrow" style="margin-bottom:8px;">Command / artifact</p><pre class="pipe-cmd-box"><code>' + escapeHtml(s.cmd) + "</code></pre></div>";
    }

    tabs.forEach(function (tab) {
      tab.addEventListener("click", function () {
        render(Number(tab.getAttribute("data-pipe")));
      });
    });

    render(0);
  }

  /* ---------- 4. INTERACTIVE STDLIB EXPLORER ---------- */
  const STDLIB_MODS = [
    {
      name: "std/fs",
      cat: "io",
      path: "std/fs.hln",
      summary: "64-bit streaming & random-access File handles, metadata, dirs, symlinks, temp_dir.",
      apis: ["File", "open_read", "open_create", "read_at", "write_at", "seek", "sync", "truncate", "read_bytes", "list_dir", "mkdir_all", "remove_all", "temp_dir"],
      limits: "Works on POSIX and Win32 (CreateFileW). On Windows, chmod is a path-existence check and symlink requires developer mode or privileges.",
      code:
`import fs

def peek_header(p: String) -> Result[Array[U8], String]
  f = fs.open_read(p)?
  defer f.close()
  buf: Array[U8] = [0, 0, 0, 0]
  _ = f.read_exact_at(buf.as_slice, 512)?
  Result[Array[U8], String].ok(buf)
end`
    },
    {
      name: "std/io",
      cat: "io",
      path: "std/io.hln",
      summary: "ByteBuf, SliceReader, off-GC BufReader with read_line, and copy_chunked.",
      apis: ["ByteBuf", "SliceReader", "BufReader", "read_line", "copy_chunked"],
      limits: "BufReader allocates its scratch buffer off the GC heap via Heap.alloc_slice; close with defer br.close().",
      code:
`import fs
import io

def copy_stream(src_p: String, dst_p: String) -> Result[U64, String]
  src = fs.open_read(src_p)?
  defer src.close()
  dst = fs.open_create(dst_p)?
  defer dst.close()
  io.copy_chunked(src, dst, 65536)
end`
    },
    {
      name: "std/http",
      cat: "net",
      path: "std/http.hln",
      summary: "HTTP/1.1 + HTTPS client (chunked, redirects, gzip) and concurrent server with SSE.",
      apis: ["get", "get_bytes", "request_url", "post_json_url", "HttpServer", "accept_conn", "start_sse", "send_sse_event", "ok_bytes", "query_param"],
      limits: "HTTP/1.1 framing (Content-Length, chunked, gzip, 301-308 redirects, and SSE); no HTTP/2 or server-side TLS listener.",
      code:
`import http

def fetch_release(url_s: String) -> Result[Array[U8], String]
  http.get_bytes(url_s)
end`
    },
    {
      name: "std/tls",
      cat: "net",
      path: "std/tls.hln",
      summary: "OS-verified TLS 1.2/1.3 client streams (OpenSSL dlopen on POSIX, Schannel on Windows).",
      apis: ["TlsStream", "connect", "wrap_client", "connect_insecure", "read_bytes", "write_bytes", "set_timeout_ms"],
      limits: "Outgoing verified client TLS only (no server-side TLS listener); requires system libssl.so.3/1.1 on Linux or built-in Schannel on Windows.",
      code:
`import tls

def check_tls(host: String) -> Result[String, String]
  s = tls.connect(host, 443, 10000)?
  defer s.close()
  _ = s.write_str("HEAD / HTTP/1.1\\r\\nHost: #{host}\\r\\nConnection: close\\r\\n\\r\\n")?
  s.read_str(512)
end`
    },
    {
      name: "std/url",
      cat: "net",
      path: "std/url.hln",
      summary: "HTTP/HTTPS URL parser (including bracketed IPv6) and relative redirect resolution.",
      apis: ["Url", "parse", "resolve_redirect", "host_header", "request_target", "origin"],
      limits: "Parses http:// and https:// URLs with authority, port, path, and query.",
      code:
`import url

def next_loc(cur: Url, loc: String) -> Result[Url, String]
  url.resolve_redirect(cur, loc)
end`
    },
    {
      name: "std/net",
      cat: "net",
      path: "std/net.hln",
      summary: "Dual-stack IPv4/IPv6 TCP & UDP sockets, OS DNS resolution, and socket timeouts.",
      apis: ["resolve", "tcp_listen", "tcp_connect", "tcp_connect_timeout", "TcpStream.set_timeout_ms", "udp_bind", "UdpSocket"],
      limits: "Blocking BSD/Winsock2 sockets with per-socket millisecond timeouts (no epoll/IOCP async event loop yet).",
      code:
`import net

def connect_host(host: String, port: U16) -> Result[TcpStream, String]
  conn = net.tcp_connect_timeout(host, port, 5000)?
  _ = conn.set_timeout_ms(5000)
  Result[TcpStream, String].ok(conn)
end`
    },
    {
      name: "std/archive/tar",
      cat: "binary",
      path: "std/archive/tar.hln",
      summary: "Pure-H POSIX USTAR, PAX extended-header, and GNU LongLink .tar / .tar.gz extractor.",
      apis: ["TarEntry", "read_tar", "extract_tar", "extract_tar_gz"],
      limits: "Read/extract support; rejects '..', absolute/drive paths, and skips symlinks/hardlinks to prevent link-escape writes.",
      code:
`import "std/archive/tar" as tar

def unpack_pkg(gz: Slice[U8], dst: String) -> Result[Usize, String]
  tar.extract_tar_gz(gz, dst, true)
end`
    },
    {
      name: "std/binary",
      cat: "binary",
      path: "std/binary.hln",
      summary: "@[nogc] little-endian and big-endian U16/U32/U64 decoders & encoders.",
      apis: ["@[nogc] get_u16_le", "@[nogc] get_u32_le", "@[nogc] get_u64_le", "@[nogc] get_u32_be", "@[nogc] put_u64_le", "ptr_get_u32_le"],
      limits: "Slice helpers are bounds-checked; ptr_* helpers perform unchecked pointer indexing for hot loops.",
      code:
`import binary

@[nogc]
def read_gpt_lba(sector: Slice[U8]) -> U64
  binary.get_u64_le(sector, 24)
end`
    },
    {
      name: "std/utf16",
      cat: "binary",
      path: "std/utf16.hln",
      summary: "UTF-8 <-> UTF-16LE, UTF-16BE, and U16 code units with full 4-byte surrogate pairs.",
      apis: ["encode_le", "encode_be", "encode_units", "decode_le", "decode_be", "decode_units"],
      limits: "Invalid UTF-8 or unpaired surrogates map to U+FFFD replacement characters.",
      code:
`import utf16

def roundtrip(name: String) -> String
  raw = utf16.encode_le(name)
  utf16.decode_le(raw.as_slice)
end`
    },
    {
      name: "std/hex",
      cat: "binary",
      path: "std/hex.hln",
      summary: "Lowercase/uppercase hex encoding and strict Result-returning decoding.",
      apis: ["encode", "encode_upper", "decode"],
      limits: "decode rejects odd-length strings and any non-hex ASCII byte.",
      code:
`import hex

def show_digest(bytes: Slice[U8]) -> String
  hex.encode(bytes)
end`
    },
    {
      name: "std/rand",
      cat: "binary",
      path: "std/rand.hln",
      summary: "OS CSPRNG via getrandom (Linux) and dynamically loaded BCryptGenRandom (Windows).",
      apis: ["@[nogc] fill_bytes", "bytes", "u64", "hex_token"],
      limits: "Backed strictly by the OS CSPRNG; returns an error if the OS entropy call fails.",
      code:
`import rand

def session_token() -> Result[String, String]
  rand.hex_token(24)
end`
    },
    {
      name: "std/process",
      cat: "os",
      path: "std/process.hln",
      summary: "Shell-free spawn_argv/capture, streaming spawn_piped, look_path, exe_path, interrupt flag.",
      apis: ["spawn_argv", "run_argv", "capture", "spawn_piped", "PipedProcess", "look_path", "exe_path", "watch_interrupt", "interrupted", "exit"],
      limits: "Interrupt handling exposes an async-signal-safe boolean flag (SIGINT/SIGTERM on Linux, SetConsoleCtrlHandler on Windows).",
      code:
`import process

def probe_tool(name: String) -> String
  p = process.look_path(name) ?? return "missing"
  match process.capture(p, ["--version"])
  when .ok(out)
    out.stdout
  when .err(e)
    e
  end
end`
    },
    {
      name: "std/thread",
      cat: "os",
      path: "std/thread.hln",
      summary: "GC-registered OS threads (pthreads / Win32 threads), Mutex, CondVar, and Channel[T].",
      apis: ["spawn", "Thread.join", "Mutex", "CondVar", "Channel[T]"],
      limits: "Channel[T] is unbounded; call defer ch.destroy() when finished to release OS sync handles.",
      code:
`import thread

def parallel_sum() -> I64
  ch = Channel[I64].new()
  defer ch.destroy()
  t = thread.spawn(fn() -> Void do _ = ch.send(42) end)
  val = ch.recv() ?? 0
  _ = t.join()
  val
end`
    },
    {
      name: "std/json",
      cat: "core",
      path: "std/json.hln",
      summary: "Recursive-descent JSON parser (JsonValue enum) and compact serializer.",
      apis: ["JsonValue", "JsonField", "parse", "stringify", "obj_get_str", "obj_get_i64", "obj_get_bool"],
      limits: "Numbers are stored as F64; \\uXXXX escapes currently decode ASCII codepoints.",
      code:
`import json

def read_name(src: String) -> Result[String, String]
  v = json.parse(src)?
  Result[String, String].ok(json.obj_get_str(v, "name") ?? "unknown")
end`
    },
    {
      name: "std/map",
      cat: "core",
      path: "std/map.hln",
      summary: "FNV-1a open-addressing StrMap/StrIntMap/StrKeyMap[V] plus generic Map[K, V] & Set[T].",
      apis: ["StrMap", "StrIntMap", "StrKeyMap[V]", "all_keys", "Map[K, V]", "Set[T]", "@[nogc] fnv1a"],
      limits: "Str* maps are O(1) hash tables; generic Map[K, V] and Set[T] use O(n) linear scans for small collections.",
      code:
`import map

def headers_example() -> Array[String]
  m = StrMap.new()
  m.set("X-App", "H")
  m.all_keys()
end`
    },
    {
      name: "std/str",
      cat: "core",
      path: "std/str.hln",
      summary: "ASCII string search, trim/trim_right, split/fields, replace_all, equal_fold, parse_i64/u64.",
      apis: ["trim", "trim_right", "split", "fields", "join", "replace_all", "equal_fold", "parse_i64", "parse_u64"],
      limits: "Case folding and whitespace trimming operate on ASCII bytes, not full Unicode tables.",
      code:
`import str

def parse_cols(line: String) -> Array[String]
  str.fields(str.trim(line))
end`
    },
    {
      name: "std/time",
      cat: "os",
      path: "std/time.hln",
      summary: "@[nogc] wall-clock & monotonic timers, sleep_ms, Stopwatch, and UTC DateTime.",
      apis: ["@[nogc] now_ms", "@[nogc] monotonic_ns", "@[nogc] sleep_ms", "Stopwatch", "DateTime", "@[nogc] utc_from_unix_sec", "@[nogc] now_utc"],
      limits: "Calendar conversion is UTC only (no local timezone database).",
      code:
`import time

def elapsed_demo() -> I64
  sw = Stopwatch.new()
  time.sleep_ms(10)
  sw.elapsed_ms()
end`
    },
    {
      name: "std/env",
      cat: "os",
      path: "std/env.hln",
      summary: "Environment variables, cwd, CLI args, os_name, arch_name, and home_dir.",
      apis: ["get", "get_or", "set", "unset", "cwd", "os_name", "arch_name", "home_dir"],
      limits: "os_name returns \"linux\" or \"windows\"; arch_name returns \"x86_64\".",
      code:
`import env

def host_label() -> String
  "#{env.os_name()}/#{env.arch_name()}"
end`
    },
    {
      name: "std/path",
      cat: "io",
      path: "std/path.hln",
      summary: "Cross-platform '/' and '\\' path splitting, joining, stem, and extension helpers.",
      apis: ["dirname", "basename", "extension", "stem", "join", "has_ext"],
      limits: "Lexical path manipulation only; use fs.realpath for filesystem canonicalization.",
      code:
`import path

def out_name(src: String) -> String
  path.join(path.dirname(src), path.stem(src) + ".obj")
end`
    },
    {
      name: "std/args",
      cat: "core",
      path: "std/args.hln",
      summary: "GNU-style --key=val, -k val, boolean flags, and -- positional parser.",
      apis: ["ArgParser", "register_flag", "parse", "has_flag", "get_opt", "positionals"],
      limits: "No automatic --help text generator; callers format usage strings directly.",
      code:
`import args
import process

def parse_cli() -> Bool
  p = ArgParser.new()
  p.register_flag("json")
  p.parse(process.args(), 1)
  p.has_flag("json")
end`
    },
    {
      name: "std/math",
      cat: "core",
      path: "std/math.hln",
      summary: "@[nogc] libm float bindings plus integer pow_i64, gcd, lcm, and clamp helpers.",
      apis: ["@[nogc] sqrt", "@[nogc] sin", "@[nogc] cos", "@[nogc] pow_f64", "@[nogc] pow_i64", "@[nogc] gcd", "@[nogc] clamp_i64"],
      limits: "Exposes the core libm subset used by benchmarks and tools.",
      code:
`import math

@[nogc]
def hyp(a: F64, b: F64) -> F64
  math.sqrt(a * a + b * b)
end`
    },
    {
      name: "std/result",
      cat: "core",
      path: "std/result.hln",
      summary: "Generic Result[T, E] enum integrating directly with postfix ? error propagation.",
      apis: ["Result[T, E]", "is_ok", "is_err", "unwrap_or"],
      limits: "Any user enum with single-payload ok(T) and err(E) variants also works with ?.",
      code:
`import result

def or_zero(r: Result[I64, String]) -> I64
  result.unwrap_or(r, 0)
end`
    },
    {
      name: "std/test",
      cat: "core",
      path: "std/test.hln",
      summary: "Native assertion helpers paired with the built-in hlc test runner.",
      apis: ["assert", "assert_eq", "assert_neq", "assert_eq_str", "fail", "fail_count"],
      limits: "Discovers zero-parameter non-generic def test_*() functions in *_test.hln files.",
      code:
`import test

def test_addition() -> Void
  test.assert_eq(2 + 2, 4, "2 + 2")
end`
    },
    {
      name: "std/sync",
      cat: "os",
      path: "std/sync.hln",
      summary: "@[nogc] AtomicI32/U32/I64/U64/Usize/Bool, memory fences, cpu_pause, and SpinLock.",
      apis: ["AtomicI32", "AtomicU32", "AtomicI64", "AtomicU64", "AtomicUsize", "AtomicBool", "SpinLock", "fence_seq_cst", "cpu_pause"],
      limits: "Built on LLVM atomicrmw/cmpxchg/fence intrinsics with compile-time orderings 0..4; SpinLock spins in user space rather than parking OS threads.",
      code:
`import sync

@[nogc]
def bump(c: Ptr[AtomicU64]) -> U64
  c.fetch_add(1) + 1
end`
    },
    {
      name: "std/ffi",
      cat: "interop",
      path: "std/ffi.hln",
      summary: "Runtime shared-library loading (dlopen/dlsym on POSIX, LoadLibraryA/GetProcAddress on Win32).",
      apis: ["DynLib", "@[nogc] open_cstr", "open", "@[nogc] open_self", "@[nogc] sym_cstr", "sym", "@[nogc] close", "last_error"],
      limits: "Uses ANSI LoadLibraryA paths on Windows (not wide UTF-16 LoadLibraryW); open_cstr/sym_cstr work under --no-gc.",
      code:
`import ffi

@[nogc]
def load_fn(lib_p: Ptr[U8], sym_p: Ptr[U8]) -> Ptr[Void]?
  lib = ffi.open_cstr(lib_p, ffi.rtld_now) ?? return nil
  lib.sym_cstr(sym_p)
end`
    },
    {
      name: "std/hash/sha256",
      cat: "binary",
      path: "std/hash/sha256.hln",
      summary: "Pure-H FIPS 180-4 SHA-256 streaming hasher, hex helper, and @[nogc] fixed digest.",
      apis: ["Sha256", "update", "finish", "hex_digest", "sum_hex", "@[nogc] digest"],
      limits: "Pure H software implementation (no hardware SHA-NI intrinsics yet); digest() runs in @[nogc] and --no-gc modes.",
      code:
`import "std/hash/sha256" as sha256

@[nogc]
def block_hash(buf: Slice[U8]) -> StaticArray[U8, 32]
  sha256.digest(buf)
end`
    },
    {
      name: "std/hash/sha1",
      cat: "binary",
      path: "std/hash/sha1.hln",
      summary: "Pure-H FIPS 180-4 SHA-1 streaming hasher, hex helper, and @[nogc] 20-byte digest.",
      apis: ["Sha1", "update", "finish", "hex_digest", "sum_hex", "@[nogc] digest"],
      limits: "Provided for legacy checksum/protocol compatibility (e.g. WIM/Git); use SHA-256 for collision resistance.",
      code:
`import "std/hash/sha1" as sha1

def hex_of(buf: Slice[U8]) -> String
  sha1.sum_hex(buf)
end`
    },
    {
      name: "std/hash/crc32",
      cat: "binary",
      path: "std/hash/crc32.hln",
      summary: "@[nogc] IEEE 802.3 CRC-32 checksum (0xEDB88320) for gzip, ZIP, PNG, and GPT.",
      apis: ["@[nogc] init", "@[nogc] update", "@[nogc] final", "@[nogc] sum"],
      limits: "Byte-at-a-time polynomial loop in @[nogc] H (no PCLMULQDQ SIMD table yet).",
      code:
`import "std/hash/crc32" as crc32

@[nogc]
def check_sector(buf: Slice[U8]) -> U32
  crc32.sum(buf)
end`
    },
    {
      name: "std/hash/adler32",
      cat: "binary",
      path: "std/hash/adler32.hln",
      summary: "@[nogc] RFC 1950 Adler-32 rolling checksum (modulo 65521) for zlib streams.",
      apis: ["@[nogc] init", "@[nogc] update", "@[nogc] sum"],
      limits: "Computes RFC 1950 Adler-32 over byte slices with zero heap allocation.",
      code:
`import "std/hash/adler32" as adler32

@[nogc]
def checksum(buf: Slice[U8]) -> U32
  adler32.sum(buf)
end`
    },
    {
      name: "std/compress/flate",
      cat: "binary",
      path: "std/compress/flate.hln",
      summary: "Pure-H RFC 1951 raw DEFLATE decompressor (stored/fixed/dynamic) and LZ77 encoder.",
      apis: ["inflate", "deflate"],
      limits: "inflate decodes all RFC 1951 block types; deflate emits stored or fixed-Huffman blocks (not dynamic Huffman trees) and uses GC Array[U8].",
      code:
`import "std/compress/flate" as flate

def roundtrip(src: Slice[U8]) -> Result[Array[U8], String]
  packed = flate.deflate(src)
  flate.inflate(packed.as_slice)
end`
    },
    {
      name: "std/compress/gzip",
      cat: "binary",
      path: "std/compress/gzip.hln",
      summary: "Pure-H RFC 1952 multi-member gzip decompressor (CRC-32 + ISIZE) and compressor.",
      apis: ["decompress", "compress"],
      limits: "In-memory Slice[U8] -> Array[U8] API (requires GC mode; not streaming).",
      code:
`import "std/compress/gzip" as gzip

def unpack(gz: Slice[U8]) -> Result[Array[U8], String]
  gzip.decompress(gz)
end`
    },
    {
      name: "std/compress/bzip2",
      cat: "binary",
      path: "std/compress/bzip2.hln",
      summary: "Pure-H BZh1..BZh9 multi-stream bzip2 decompressor with block & stream CRC checks.",
      apis: ["decompress"],
      limits: "Decompression only (no bzip2 compressor); allocates block tables via GC Array.",
      code:
`import "std/compress/bzip2" as bzip2

def unpack_bz2(raw: Slice[U8]) -> Result[Array[U8], String]
  bzip2.decompress(raw)
end`
    },
    {
      name: "std/compress/zip",
      cat: "binary",
      path: "std/compress/zip.hln",
      summary: "Pure-H ZIP archive reader and writer (Store method 0 & Deflate method 8).",
      apis: ["open_bytes", "ZipArchive.find_entry", "ZipArchive.read_entry_bytes", "ZipWriter", "add_stored", "add_deflated"],
      limits: "Standard 32-bit ZIP central directory; ZIP64 and encrypted entries are rejected.",
      code:
`import "std/compress/zip" as zip

def extract_readme(raw: Slice[U8]) -> Result[Array[U8], String]
  za = zip.open_bytes(raw)?
  e = za.find_entry("README.txt") ?? return Result[Array[U8], String].err("missing")
  za.read_entry_bytes(e)
end`
    },
    {
      name: "std/interop/dotnet",
      cat: "interop",
      path: "std/interop/dotnet.hln",
      summary: "Dynamic CoreCLR hostfxr loader (Linux libhostfxr.so & Windows UTF-16LE hostfxr.dll).",
      apis: ["open", "open_with_root", "DotNetHost.get_unmanaged_fn", "DotNetHost.get_delegate_fn", "close"],
      limits: "Calls C-ABI primitives and sequential structs through native function pointers; zero -lhostfxr link dependency.",
      code:
`import "std/interop/dotnet" as dotnet

def call_cs(cfg: String, dll: String) -> I64
  h = dotnet.open(cfg) ?? return -1
  defer h.close()
  p = h.get_unmanaged_fn(dll, "Demo.Ops, Demo", "Add") ?? return -1
  add = p.as_fn[@[nogc] Fn(I64, I64) -> I64]()
  add(20, 22)
end`
    },
    {
      name: "std/interop/druntime",
      cat: "interop",
      path: "std/interop/druntime.hln",
      summary: "Starts D's runtime (rt_init/rt_term) and pins D GC heap objects via DRootPin.",
      apis: ["@[nogc] init", "@[nogc] term", "@[nogc] gc_add_root", "@[nogc] gc_collect", "DRootPin"],
      limits: "Requires linking LDC druntime/phobos libraries for GC-enabled D modules (-betterC needs only extern \"C\").",
      code:
`import "std/interop/druntime" as drt

def with_d() -> Bool
  if !drt.init()
    return false
  end
  defer drt.term()
  true
end`
    },
    {
      name: "std/interop/objc",
      cat: "interop",
      path: "std/interop/objc.hln",
      summary: "Linux GCC/GNUstep libobjc runtime bridge via objc_msg_lookup and H IMP callbacks.",
      apis: ["@[nogc] get_class", "@[nogc] sel", "@[nogc] send_i64_1", "@[nogc] allocate_class_pair", "@[nogc] add_method"],
      limits: "Targets Linux GCC/GNUstep libobjc (objc_msg_lookup) only — not Apple macOS objc_msgSend.",
      code:
`import "std/interop/objc" as objc

@[nogc]
def lookup(obj: Ptr[Void]) -> I64
  objc.send_i64(obj, "value")
end`
    }
  ];

  function initStdlibExplorer() {
    const grid = document.getElementById("stdlib-grid");
    const inspector = document.getElementById("stdlib-inspector");
    const search = document.getElementById("stdlib-search");
    const catBtns = Array.from(document.querySelectorAll("[data-cat]"));
    if (!grid || !inspector) return;

    let activeCat = "all";
    let query = "";
    let selectedName = STDLIB_MODS[0].name;

    function renderInspector(mod) {
      const srcUrl = REPO_URL + "/blob/main/" + mod.path;
      const wikiUrl = mod.cat === "interop"
        ? REPO_URL + "/blob/main/wiki/Foreign-Interop.md"
        : REPO_URL + "/blob/main/wiki/Standard-Library.md";

      inspector.innerHTML =
        '<div class="mod-inspector-head">' +
          "<div><h3><code>" + escapeHtml(mod.name) + '</code></h3><p style="margin:6px 0 0;font-size:13.5px;color:var(--muted);">' + escapeHtml(mod.summary) + "</p></div>" +
          '<span class="badge badge-crimson">' + escapeHtml(mod.cat) + "</span>" +
        "</div>" +
        '<div class="mod-inspector-body">' +
          '<p class="eyebrow" style="margin-bottom:6px;">Key symbols</p>' +
          '<div class="api-chips">' + mod.apis.map(function (a) { return '<span class="api-chip">' + escapeHtml(a) + "</span>"; }).join("") + "</div>" +
          "<pre><code>" + highlightH(mod.code) + "</code></pre>" +
          '<div class="pipe-limit" style="margin-top:14px;">' + escapeHtml(mod.limits) + "</div>" +
          '<div class="mod-links">' +
            '<a href="' + srcUrl + '" target="_blank" rel="noopener noreferrer">View ' + escapeHtml(mod.path) + " &rarr;</a>" +
            '<a href="' + wikiUrl + '" target="_blank" rel="noopener noreferrer">Wiki reference &rarr;</a>' +
          "</div>" +
        "</div>";
    }

    function renderGrid() {
      const q = query.trim().toLowerCase();
      const filtered = STDLIB_MODS.filter(function (m) {
        if (activeCat !== "all" && m.cat !== activeCat) return false;
        if (!q) return true;
        return m.name.toLowerCase().includes(q) ||
          m.summary.toLowerCase().includes(q) ||
          m.apis.some(function (a) { return a.toLowerCase().includes(q); });
      });

      if (!filtered.length) {
        grid.innerHTML = '<div class="verdict-box" style="grid-column:1/-1;margin:0;"><strong>No matching modules</strong>Try clearing the search query or switching back to All.</div>';
        return;
      }

      if (!filtered.some(function (m) { return m.name === selectedName; })) {
        selectedName = filtered[0].name;
      }

      grid.innerHTML = filtered.map(function (m) {
        const isSel = m.name === selectedName;
        return '<button class="mod-card' + (isSel ? " is-selected" : "") + '" type="button" data-mod="' + escapeHtml(m.name) + '">' +
          '<div class="mod-card-top"><span class="mod-name">' + escapeHtml(m.name) + '</span><span class="mod-tag">' + escapeHtml(m.cat) + "</span></div>" +
          '<span class="mod-summary">' + escapeHtml(m.summary) + "</span>" +
          "</button>";
      }).join("");

      grid.querySelectorAll("[data-mod]").forEach(function (card) {
        card.addEventListener("click", function () {
          selectedName = card.getAttribute("data-mod");
          renderGrid();
        });
      });

      const current = STDLIB_MODS.find(function (m) { return m.name === selectedName; }) || filtered[0];
      renderInspector(current);
    }

    catBtns.forEach(function (btn) {
      btn.addEventListener("click", function () {
        activeCat = btn.getAttribute("data-cat");
        catBtns.forEach(function (b) { b.setAttribute("aria-pressed", b === btn ? "true" : "false"); });
        renderGrid();
      });
    });

    if (search) {
      search.addEventListener("input", function () {
        query = search.value;
        renderGrid();
      });
    }

    window.__hSelectStdlib = function (modName) {
      activeCat = "all";
      query = "";
      if (search) search.value = "";
      catBtns.forEach(function (b) { b.setAttribute("aria-pressed", b.getAttribute("data-cat") === "all" ? "true" : "false"); });
      selectedName = modName;
      renderGrid();
    };

    renderGrid();
  }

  /* ---------- 5. INTERACTIVE FOREIGN INTEROP ---------- */
  const INTEROP_DATA = {
    c: {
      leftTitle: "C header (math.h / libc)",
      leftCode:
`/* Direct C ABI — zero wrapper needed */
int64_t hl_win_c_mul_add(int64_t a, int64_t b, int64_t c) {
  return a * b + c;
}`,
      rightTitle: "H caller (direct extern \"C\")",
      rightCode:
`extern "C" def hl_win_c_mul_add(
  a: I64, b: I64, c: I64
) -> I64 = "hl_win_c_mul_add"

@[nogc]
def main() -> I32
  v = hl_win_c_mul_add(6, 7, 10)  # 52
  0
end`,
      note: 'extern "C" compiles to a direct native call with target-aware C ABI struct passing (SysV64, Win64, AAPCS64, AAPCS32, x86) and is allowed inside @[nogc]. Plain string literals coerce to Ptr[U8]; dynamic Strings pass via s.cstr.',
      badge: "Linux + Windows CI"
    },
    zig: {
      leftTitle: "Zig host (@import emitted .zig)",
      leftCode:
`const hmod = @import("packet_mod.zig");

pub fn main() void {
    const hdr = hmod.T_PktHdr{
        .tag = 7, .magic = 0x12345678, .flags = 3,
    };
    const res = hmod.pkt_mix(0x50, 10);
    _ = .{ hdr, res };
}`,
      rightTitle: "H source (hlc --no-gc --emit-zig)",
      rightCode:
`@[packed]
struct PktHdr
  tag: U8
  magic: U32
  flags: U16
end

@[export("pkt_mix")]
@[nogc]
def pkt_mix(a: I64, b: I64) -> I64
  ((a.to_u64 ^ 0x55) << 1).to_i64 + b
end`,
      note: 'hlc --emit-zig emits standalone Zig source with zero @import("std") dependency for direct @import or zig build-obj (--backend zig). Tested with Zig 0.17.1 on x86_64 and AArch64; closures and full stdlib GC apps are not yet supported on --backend zig.',
      badge: "Zero-std .zig"
    },
    cpp: {
      leftTitle: "examples/cpp_real_header/ledger.hpp",
      leftCode:
`namespace bank {
enum class EntryKind { Deposit = 1, Withdraw = 2 };

class Ledger {
public:
  Ledger(const std::string& owner, int64_t initial);
  int64_t apply(int64_t delta);
  int64_t apply(int64_t delta, const std::string& note);
  std::string summary() const;
};
}`,
      rightTitle: "Generated H wrapper (hl-bindgen-cpp)",
      rightCode:
`import "ledger_bind" as lb

def main() -> I32
  acct = Ledger.new("Grace", 120)
  defer acct.destroy()
  _ = acct.apply_2(30, "bonus")
  err = lb.last_error()  # C++ exceptions trapped in shim
  puts(acct.summary())
  0
end`,
      note: "hl-bindgen-cpp generates a C++17 extern \"C\" shim trapping exceptions in thread_local storage (--abi itanium|msvc, --dll). Tested on ledger.hpp with g++, MinGW, and MSVC cl.exe /W3 /WX — not every arbitrary C++ header.",
      badge: "g++ · MinGW · MSVC CI"
    },
    dotnet: {
      leftTitle: "examples/dotnet_bindgen/bindings.json",
      leftCode:
`{
  "csharp": {
    "methods": [
      { "name": "AddMul", "params": ["I64","I64","I64"], "ret": "I64" }
    ]
  },
  "fsharp": {
    "unions": [
      { "name": "Shape", "cases": ["Point", "Circle(F64)", "Rect(F64,F64)"] }
    ]
  }
}`,
      rightTitle: "Generated H caller (dynamic hostfxr)",
      rightCode:
`import "dotnet_gen_bind" as gen

def run_dotnet(cfg: String, cs_dll: String, fs_dll: String) -> Void
  host = dotnet.open(cfg) ?? return
  defer host.close()
  sum = gen.cs_add_mul(host, cs_dll, 6, 6, 6)
  s = gen.fs_scale_shape(host, fs_dll, Shape.rect(5.0, 8.0), 2.0)
  # Two-way F# discriminated union round-trip via sequential struct
end`,
      note: "hl-bindgen-dotnet writes C# [UnmanagedCallersOnly] exports, two-way F# union mappers, and H wrappers. Loads libhostfxr.so or Windows UTF-16LE hostfxr.dll dynamically (zero -lhostfxr).",
      badge: "Linux + Windows .NET 10 CI"
    },
    d: {
      leftTitle: "examples/d_interop/greeter.d",
      leftCode:
`extern (C) void* d_account_new(const char* name, long initial) {
  return cast(void*) new Account(name.fromStringz.idup, initial);
}
extern (C) long d_account_deposit(void* p, long amt) {
  auto a = cast(Account) p;
  a.balance += amt;
  return a.balance;
}`,
      rightTitle: "H caller (std/interop/druntime)",
      rightCode:
`import "std/interop/druntime" as druntime

def main() -> I32
  if !druntime.init()
    return 1
  end
  defer druntime.term()
  acct = d_account_new("Ada", 100)
  pin = DRootPin.new(acct)
  defer pin.unpin()
  druntime.gc_collect()
  0
end`,
      note: "D -betterC needs only extern \"C\". For GC-enabled D modules, std/interop/druntime initializes druntime and pins D heap objects across D collections.",
      badge: "Linux LDC tested"
    },
    objc: {
      leftTitle: "GNUstep libobjc runtime (Linux)",
      leftCode:
`/* Dynamic message lookup via objc_msg_lookup */
IMP imp = objc_msg_lookup(obj, sel_registerName("add:"));
int64_t res = ((int64_t (*)(void*, SEL, int64_t))imp)(obj, sel, 5);`,
      rightTitle: "H caller (std/interop/objc)",
      rightCode:
`import "std/interop/objc" as objc

@[nogc]
def imp_add(self_p: Ptr[Void], _cmd: Ptr[Void], x: I64) -> I64
  x + 10
end

# Register @[nogc] H function as IMP ("q@:q") and dispatch
# objc.send_i64_1(instance, "add:", 32)  => 42`,
      note: "Targets Linux GCC / GNUstep libobjc (objc_msg_lookup). Apple macOS objc_msgSend is not implemented.",
      badge: "Linux libobjc only"
    }
  };

  function initInterop() {
    const tabs = Array.from(document.querySelectorAll("[data-interop]"));
    const stage = document.getElementById("interop-stage");
    if (!tabs.length || !stage) return;

    function render(key) {
      const d = INTEROP_DATA[key];
      tabs.forEach(function (t) {
        t.setAttribute("aria-selected", t.getAttribute("data-interop") === key ? "true" : "false");
      });
      stage.innerHTML =
        '<div class="interop-grid">' +
          '<div class="interop-pane"><div class="interop-pane-head"><span>' + escapeHtml(d.leftTitle) + "</span></div><pre><code>" + escapeHtml(d.leftCode) + "</code></pre></div>" +
          '<div class="interop-pane"><div class="interop-pane-head"><span>' + escapeHtml(d.rightTitle) + "</span></div><pre><code>" + highlightH(d.rightCode) + "</code></pre></div>" +
        "</div>" +
        '<div class="interop-foot"><p>' + escapeHtml(d.note) + '</p><span class="badge badge-crimson">' + escapeHtml(d.badge) + "</span></div>";
    }

    tabs.forEach(function (t) {
      t.addEventListener("click", function () {
        render(t.getAttribute("data-interop"));
      });
    });

    render("c");
  }

  /* ---------- 6. INSTALL SWITCHER ---------- */
  const INSTALL_TABS = {
    gcc: {
      code:
`git clone https://github.com/buntatoes/h-lang.git
cd h-lang
make bootstrap
make test
./scripts/install.sh
hlc run examples/hello.hln`,
      note: "Installs hlc, hlpkg, hlfmt, hl-lsp, hl-bindgen-cpp, hl-bindgen-dotnet, hlcheck, hlrun, std/, libhl_runtime_h.o, and libhl_runtime_nogc.a to ~/.local."
    },
    nollvm: {
      code:
`git clone https://github.com/buntatoes/h-lang.git
cd h-lang
NO_LLVM=1 ./scripts/bootstrap.sh

# Compile via C or Zig backends without libLLVM:
./build/bin/hlc --backend zig --no-gc -c --target aarch64-linux-gnu mod.hln -o mod.o
./build/bin/hlc --no-gc --emit-zig mod.hln -o mod.zig`,
      note: "Builds a self-hosted hlc from bootstrap/hlc_seed_nollvm.c with zero libLLVM and zero libgc (falls back automatically if llvm-config is not installed)."
    },
    clang: {
      code:
`git clone https://github.com/buntatoes/h-lang.git
cd h-lang
CC=clang ./scripts/bootstrap.sh
make test
./scripts/build-self.sh`,
      note: "Bootstraps bootstrap/hlc_seed.c with Clang and rebuilds the entire toolchain from the installed hlc."
    },
    win: {
      code:
`# Cross-build Windows x86_64 .exe/.dll binaries via MinGW (+ local Wine smoke check)
make windows

# Or emit an MSVC COFF object / --no-gc DLL object for cl.exe & link.exe
./build/bin/hlc --no-gc -c --target x86_64-pc-windows-msvc plugin.hln -o plugin.obj`,
      note: "Native Windows MSVC cl.exe/link.exe and .NET 10 hostfxr.dll are exercised on every push in GitHub Actions."
    },
    toml: {
      code:
`# Seed a new project and pin local or SHA-256-locked remote packages
hlpkg seed myapp
hlpkg pin ../local_math
hlpkg pin owner/router@v0.1.0

# Sync locked dependencies on another machine or CI:
hlpkg sync --locked

# Build, run, or test:
hlc build   |   hlc run   |   hlc test`,
      note: "Local path dependencies stay offline and lockfile-free; remote GitHub/URL archives are verified by SHA-256 in h.lock."
    }
  };

  function initInstallTabs() {
    const tabs = Array.from(document.querySelectorAll("[data-install]"));
    const codeEl = document.getElementById("install-code");
    const noteEl = document.getElementById("install-note");
    const copyBtn = document.getElementById("install-copy");
    if (!tabs.length || !codeEl) return;

    let current = "gcc";

    function render(key) {
      current = key;
      const d = INSTALL_TABS[key];
      tabs.forEach(function (t) { t.setAttribute("aria-selected", t.getAttribute("data-install") === key ? "true" : "false"); });
      codeEl.textContent = d.code;
      if (noteEl) noteEl.textContent = d.note;
    }

    tabs.forEach(function (t) {
      t.addEventListener("click", function () { render(t.getAttribute("data-install")); });
    });

    if (copyBtn) {
      copyBtn.addEventListener("click", function () {
        copyText(INSTALL_TABS[current].code).then(function () { flashCopyButton(copyBtn, "Copy"); });
      });
    }

    render("gcc");
  }

  /* ---------- 8. QUICK JUMP PALETTE (/ or Ctrl+K) ---------- */
  function initQuickJump() {
    const modal = document.getElementById("jump-modal");
    const input = document.getElementById("jump-input");
    const results = document.getElementById("jump-results");
    const openBtn = document.getElementById("jump-open");
    const closeBtn = document.getElementById("jump-close");
    if (!modal || !input || !results) return;

    const items = [
      { label: "Lab: Names & [...] Lexer", hint: "#lab", run: function () { location.hash = "#lab"; if (window.__hSelectLab) window.__hSelectLab("lexer"); } },
      { label: "Lab: nil, Bool? & Flow Narrowing", hint: "#lab", run: function () { location.hash = "#lab"; if (window.__hSelectLab) window.__hSelectLab("nil"); } },
      { label: "Lab: @[nogc] Allocation Verifier", hint: "#lab", run: function () { location.hash = "#lab"; if (window.__hSelectLab) window.__hSelectLab("nogc"); } },
      { label: "Lab: LLVM ABI & Memory Layout", hint: "#lab", run: function () { location.hash = "#lab"; if (window.__hSelectLab) window.__hSelectLab("abi"); } },
      { label: "Self-Hosted Compiler Pipeline", hint: "#pipeline", run: function () { location.hash = "#pipeline"; } },
      { label: "Foreign Interop (C / C++ / C# & F# / D / Obj-C)", hint: "#interop", run: function () { location.hash = "#interop"; } },
      { label: "Built with H — Cinderboot & Toolchain", hint: "#built", run: function () { location.hash = "#built"; } },
      { label: "Build & Install from Source", hint: "#install", run: function () { location.hash = "#install"; } }
    ].concat(STDLIB_MODS.map(function (m) {
      return {
        label: m.name + " — " + m.summary,
        hint: "stdlib",
        run: function () {
          location.hash = "#stdlib";
          if (window.__hSelectStdlib) window.__hSelectStdlib(m.name);
        }
      };
    }));

    let filtered = items;
    let activeIdx = 0;

    function renderResults() {
      const q = input.value.trim().toLowerCase();
      filtered = items.filter(function (it) { return !q || it.label.toLowerCase().includes(q) || it.hint.toLowerCase().includes(q); }).slice(0, 12);
      if (activeIdx >= filtered.length) activeIdx = 0;
      results.innerHTML = filtered.map(function (it, i) {
        return '<button class="modal-item' + (i === activeIdx ? " is-active" : "") + '" type="button" data-jump-i="' + i + '">' +
          "<span>" + escapeHtml(it.label) + "</span><small>" + escapeHtml(it.hint) + "</small></button>";
      }).join("");
      results.querySelectorAll("[data-jump-i]").forEach(function (btn) {
        btn.addEventListener("click", function () {
          const idx = Number(btn.getAttribute("data-jump-i"));
          close();
          if (filtered[idx]) filtered[idx].run();
        });
      });
    }

    function open() {
      modal.hidden = false;
      input.value = "";
      activeIdx = 0;
      renderResults();
      input.focus();
    }

    function close() {
      modal.hidden = true;
    }

    if (openBtn) openBtn.addEventListener("click", open);
    if (closeBtn) closeBtn.addEventListener("click", close);
    modal.addEventListener("click", function (e) { if (e.target === modal) close(); });
    input.addEventListener("input", function () { activeIdx = 0; renderResults(); });
    input.addEventListener("keydown", function (e) {
      if (e.key === "ArrowDown") { e.preventDefault(); activeIdx = (activeIdx + 1) % Math.max(1, filtered.length); renderResults(); }
      else if (e.key === "ArrowUp") { e.preventDefault(); activeIdx = (activeIdx - 1 + Math.max(1, filtered.length)) % Math.max(1, filtered.length); renderResults(); }
      else if (e.key === "Enter" && filtered[activeIdx]) { e.preventDefault(); const fn = filtered[activeIdx].run; close(); fn(); }
      else if (e.key === "Escape") close();
    });

    document.addEventListener("keydown", function (e) {
      const tag = document.activeElement && document.activeElement.tagName;
      const inField = tag === "INPUT" || tag === "TEXTAREA";
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        if (modal.hidden) open(); else close();
      } else if (e.key === "/" && !inField && modal.hidden) {
        e.preventDefault();
        open();
      } else if (e.key === "Escape" && !modal.hidden) {
        close();
      }
    });
  }

  /* ---------- 9. CHROME: THEME, MOBILE NAV, SCROLL RAIL ---------- */
  function initThemeToggle() {
    const root = document.documentElement;
    const btn = document.getElementById("theme-toggle");

    function apply(theme) {
      root.setAttribute("data-theme", theme);
      if (btn) btn.setAttribute("aria-label", theme === "dark" ? "Switch to light theme" : "Switch to dark theme");
    }

    let initial = "dark";
    try {
      const saved = localStorage.getItem("h-site-theme");
      if (saved === "light" || saved === "dark") initial = saved;
    } catch (_) {}
    apply(initial);

    if (btn) {
      btn.addEventListener("click", function () {
        const next = root.getAttribute("data-theme") === "light" ? "dark" : "light";
        apply(next);
        try { localStorage.setItem("h-site-theme", next); } catch (_) {}
      });
    }
  }

  function initMobileNav() {
    const toggle = document.getElementById("menu-toggle");
    const nav = document.getElementById("site-nav");
    if (!toggle || !nav) return;

    function close() {
      nav.classList.remove("is-open");
      toggle.setAttribute("aria-expanded", "false");
    }

    toggle.addEventListener("click", function () {
      const open = !nav.classList.contains("is-open");
      nav.classList.toggle("is-open", open);
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
    });

    nav.querySelectorAll("a").forEach(function (a) { a.addEventListener("click", close); });
    document.addEventListener("keydown", function (e) { if (e.key === "Escape") close(); });
  }

  function initScrollChrome() {
    const rail = document.getElementById("scroll-rail");
    const navLinks = Array.from(document.querySelectorAll(".site-nav a"));
    const sections = navLinks.map(function (a) { return document.querySelector(a.getAttribute("href")); }).filter(Boolean);

    function onScroll() {
      if (rail) {
        const max = document.documentElement.scrollHeight - window.innerHeight;
        rail.style.width = max > 0 ? Math.min(100, (window.scrollY / max) * 100) + "%" : "0%";
      }
      const pos = window.scrollY + 120;
      let currentId = "";
      sections.forEach(function (sec) {
        if (sec.offsetTop <= pos) currentId = "#" + sec.id;
      });
      navLinks.forEach(function (a) {
        a.classList.toggle("is-current", a.getAttribute("href") === currentId);
      });
    }

    window.addEventListener("scroll", onScroll, { passive: true });
    onScroll();
  }

  document.addEventListener("DOMContentLoaded", function () {
    initThemeToggle();
    initMobileNav();
    initScrollChrome();
    initHeroShowcase();
    initLabTabs();
    initLexerLab();
    initNilLab();
    initNogcLab();
    initAbiLab();
    initPipeline();
    initStdlibExplorer();
    initInterop();
    initInstallTabs();
    initQuickJump();
  });
})();
