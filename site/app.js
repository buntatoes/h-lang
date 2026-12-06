/* H Programming Language Website Scripts */
(function () {
  "use strict";

  const KEYWORDS = new Set([
    "def", "mut", "end", "struct", "class", "enum", "interface", "const",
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
    return text
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;");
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

      // Line comment
      if (ch === "#") {
        let j = i;
        while (j < n && src[j] !== "\n") j++;
        out += wrap("hl-comment", src.slice(i, j));
        i = j;
        continue;
      }

      // Attribute @[...] or instance field @name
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

      // Double-quoted string with #{...} interpolation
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
            if (j > segStart) {
              result += wrap("hl-string", src.slice(segStart, j));
            }
            result += wrap("hl-interp-delim", "#{");
            j += 2;
            const exprStart = j;
            let depth = 1;
            let inSubStr = false;
            while (j < n && depth > 0) {
              if (inSubStr) {
                if (src[j] === "\\") {
                  j += 2;
                  continue;
                }
                if (src[j] === '"') inSubStr = false;
                j++;
                continue;
              }
              if (src[j] === '"') {
                inSubStr = true;
              } else if (src[j] === "{") {
                depth++;
              } else if (src[j] === "}") {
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
        if (j > segStart) {
          result += wrap("hl-string", src.slice(segStart, j));
        }
        out += result;
        prevToken = '"';
        i = j;
        continue;
      }

      // Single-quoted character literal
      if (ch === "'") {
        let j = i + 1;
        while (j < n) {
          if (src[j] === "\\") {
            j += 2;
            continue;
          }
          if (src[j] === "'") {
            j++;
            break;
          }
          j++;
        }
        const tok = src.slice(i, j);
        out += wrap("hl-string", tok);
        prevToken = tok;
        i = j;
        continue;
      }

      // Numbers (hex or decimal; avoid consuming range dots in 1..=5)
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

      // Enum variant shorthand (.ok, .err)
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

      // Identifiers, keywords, constants, types, and function definitions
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

      // Multi-character operators
      let matchedOp = "";
      for (let k = 0; k < MULTI_OPS.length; k++) {
        const op = MULTI_OPS[k];
        if (src.startsWith(op, i)) {
          matchedOp = op;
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

      // Punctuation and whitespace
      if (ch === "\n") {
        prevToken = "";
      } else if (ch !== " " && ch !== "\t" && ch !== "\r") {
        prevToken = ch;
      }
      out += escapeHtml(ch);
      i++;
    }

    return out;
  }

  function initSyntaxHighlighting() {
    const blocks = document.querySelectorAll('code[data-lang="h"]');
    blocks.forEach(function (el) {
      const raw = el.textContent.replace(/^\n/, "").replace(/\n[ \t]*$/, "");
      el.dataset.rawCode = raw;
      el.innerHTML = highlightH(raw);
    });
  }

  function initShowcaseTabs() {
    const tablist = document.querySelector('[role="tablist"]');
    if (!tablist) return;

    const tabs = Array.from(tablist.querySelectorAll('[role="tab"]'));
    const panels = Array.from(document.querySelectorAll('[role="tabpanel"]'));
    const fileLabel = document.getElementById("showcase-filename");

    function activateTab(tab, moveFocus) {
      const targetId = tab.getAttribute("aria-controls");
      const filename = tab.getAttribute("data-filename") || "";

      tabs.forEach(function (t) {
        const isCurrent = t === tab;
        t.setAttribute("aria-selected", isCurrent ? "true" : "false");
        t.setAttribute("tabindex", isCurrent ? "0" : "-1");
      });

      panels.forEach(function (p) {
        const isTarget = p.id === targetId;
        p.classList.toggle("is-active", isTarget);
        p.hidden = !isTarget;
      });

      if (fileLabel && filename) {
        fileLabel.textContent = filename;
      }

      if (moveFocus) {
        tab.focus();
      }
    }

    tabs.forEach(function (tab, idx) {
      tab.addEventListener("click", function () {
        activateTab(tab, false);
      });

      tab.addEventListener("keydown", function (e) {
        let nextIdx = -1;
        if (e.key === "ArrowRight") nextIdx = (idx + 1) % tabs.length;
        else if (e.key === "ArrowLeft") nextIdx = (idx - 1 + tabs.length) % tabs.length;
        else if (e.key === "Home") nextIdx = 0;
        else if (e.key === "End") nextIdx = tabs.length - 1;

        if (nextIdx !== -1) {
          e.preventDefault();
          activateTab(tabs[nextIdx], true);
        }
      });
    });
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

  function initCopyButtons() {
    const buttons = document.querySelectorAll("[data-copy-target], [data-copy-active-tab]");
    buttons.forEach(function (btn) {
      const labelEl = btn.querySelector(".copy-label");
      const defaultLabel = labelEl ? labelEl.textContent : "Copy";
      let timer = null;

      btn.addEventListener("click", function () {
        let text = "";
        if (btn.hasAttribute("data-copy-active-tab")) {
          const activeCode = document.querySelector('.code-panel.is-active code[data-lang="h"]');
          if (activeCode) {
            text = activeCode.dataset.rawCode || activeCode.textContent;
          }
        } else {
          const id = btn.getAttribute("data-copy-target");
          const target = id ? document.getElementById(id) : null;
          if (target) {
            text = target.getAttribute("data-copy-text") || target.textContent.trim();
          }
        }
        if (!text) return;

        copyText(text).then(function () {
          btn.classList.add("is-copied");
          if (labelEl) labelEl.textContent = "Copied";
          if (timer) clearTimeout(timer);
          timer = setTimeout(function () {
            btn.classList.remove("is-copied");
            if (labelEl) labelEl.textContent = defaultLabel;
          }, 1800);
        });
      });
    });
  }

  function initBenchmarks() {
    const fills = Array.from(document.querySelectorAll(".bar-fill"));
    if (!fills.length) return;

    let barsVisible = false;
    let sieveMode = "linear";

    function applyBarWidths() {
      fills.forEach(function (bar) {
        if (!barsVisible) {
          bar.style.width = "0%";
          return;
        }
        const zoomWidth = bar.getAttribute("data-width-zoom");
        const linearWidth = bar.getAttribute("data-width");
        const width = (sieveMode === "zoom" && zoomWidth) ? zoomWidth : linearWidth;
        bar.style.width = width || "0%";
      });

      const rubyRow = document.getElementById("sieve-ruby-row");
      const rubyVal = document.getElementById("sieve-ruby-val");
      if (rubyRow && rubyVal) {
        const isZoom = sieveMode === "zoom";
        rubyRow.classList.toggle("is-hidden-zoom", isZoom);
        rubyVal.textContent = isZoom ? "585.97 ms (off-scale)" : "585.97 ms";
      }
    }

    const scaleButtons = Array.from(document.querySelectorAll("[data-bench-scale]"));
    scaleButtons.forEach(function (btn) {
      btn.addEventListener("click", function () {
        sieveMode = btn.getAttribute("data-bench-scale") || "linear";
        scaleButtons.forEach(function (b) {
          const active = b === btn;
          b.classList.toggle("is-active", active);
          b.setAttribute("aria-pressed", active ? "true" : "false");
        });
        barsVisible = true;
        applyBarWidths();
      });
    });

    const benchSection = document.getElementById("benchmarks");
    if (benchSection && "IntersectionObserver" in window) {
      const observer = new IntersectionObserver(
        function (entries) {
          entries.forEach(function (entry) {
            if (entry.isIntersecting) {
              barsVisible = true;
              applyBarWidths();
              observer.disconnect();
            }
          });
        },
        { threshold: 0.15 }
      );
      observer.observe(benchSection);
    } else {
      barsVisible = true;
      applyBarWidths();
    }
  }

  function initThemeToggle() {
    const root = document.documentElement;
    const btn = document.getElementById("theme-toggle");

    function getInitialTheme() {
      try {
        const saved = localStorage.getItem("h-site-theme");
        if (saved === "light" || saved === "dark") return saved;
      } catch (_) {}
      return "dark";
    }

    function applyTheme(theme) {
      root.setAttribute("data-theme", theme);
      if (btn) {
        btn.setAttribute(
          "aria-label",
          theme === "dark" ? "Switch to light theme" : "Switch to dark theme"
        );
      }
    }

    applyTheme(getInitialTheme());

    if (btn) {
      btn.addEventListener("click", function () {
        const current = root.getAttribute("data-theme") === "light" ? "light" : "dark";
        const next = current === "dark" ? "light" : "dark";
        applyTheme(next);
        try {
          localStorage.setItem("h-site-theme", next);
        } catch (_) {}
      });
    }
  }

  function initMobileNav() {
    const toggle = document.getElementById("menu-toggle");
    const nav = document.getElementById("site-nav");
    if (!toggle || !nav) return;

    function closeMenu() {
      nav.classList.remove("is-open");
      toggle.setAttribute("aria-expanded", "false");
    }

    toggle.addEventListener("click", function () {
      const open = !nav.classList.contains("is-open");
      nav.classList.toggle("is-open", open);
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
    });

    nav.querySelectorAll("a").forEach(function (link) {
      link.addEventListener("click", closeMenu);
    });

    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape") closeMenu();
    });
  }

  function initLab() {
    const input = document.getElementById("name-try");
    const nameOut = document.getElementById("name-verdict");
    const nilOut = document.getElementById("nil-verdict");
    const flagButtons = Array.from(document.querySelectorAll("[data-flag]"));

    function classify(raw) {
      const name = raw.trim();
      if (!name) return "Type a name. A capital letter starts a type.";
      const first = name[0];
      if (first >= "A" && first <= "Z") return name + " is a type.";
      if ((first >= "a" && first <= "z") || first === "_") return name + " is a value.";
      return "That does not start a name in H.";
    }

    function showName() {
      if (input && nameOut) nameOut.textContent = classify(input.value);
    }

    function showFlag(flag) {
      if (!nilOut) return;
      if (flag === "nil") nilOut.textContent = "nil ?? true is true. Nil is the only value that falls through.";
      else if (flag === "false") nilOut.textContent = "false ?? true is false. The false is really there.";
      else nilOut.textContent = "true ?? true is true.";
    }

    if (input) {
      const form = document.getElementById("name-form");
      if (form) {
        form.addEventListener("submit", function (e) { e.preventDefault(); });
      }
      input.addEventListener("input", showName);
      showName();
    }

    flagButtons.forEach(function (btn) {
      btn.addEventListener("click", function () {
        flagButtons.forEach(function (b) {
          b.setAttribute("aria-pressed", b === btn ? "true" : "false");
        });
        showFlag(btn.getAttribute("data-flag"));
      });
    });
    showFlag("nil");
  }

  document.addEventListener("DOMContentLoaded", function () {
    initThemeToggle();
    initMobileNav();
    initSyntaxHighlighting();
    initShowcaseTabs();
    initCopyButtons();
    initBenchmarks();
    initLab();
  });
})();
