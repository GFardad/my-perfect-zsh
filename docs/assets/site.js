(() => {
  "use strict";

  // Terminal example tabs
  const tabs = Array.from(document.querySelectorAll('[role="tab"]'));
  const panels = Array.from(document.querySelectorAll('[role="tabpanel"]'));

  function activateTab(tab, focus = false) {
    const id = tab.getAttribute("aria-controls");
    if (!id) return;
    tabs.forEach((item) => {
      const active = item === tab;
      item.setAttribute("aria-selected", active ? "true" : "false");
      item.tabIndex = active ? 0 : -1;
    });
    panels.forEach((panel) => {
      if (panel.id === id) panel.removeAttribute("hidden");
      else panel.setAttribute("hidden", "");
    });
    if (focus) tab.focus();
  }

  tabs.forEach((tab, index) => {
    tab.addEventListener("click", () => activateTab(tab));
    tab.addEventListener("keydown", (event) => {
      let next = null;
      if (event.key === "ArrowRight" || event.key === "ArrowDown") {
        next = tabs[(index + 1) % tabs.length];
      } else if (event.key === "ArrowLeft" || event.key === "ArrowUp") {
        next = tabs[(index - 1 + tabs.length) % tabs.length];
      } else if (event.key === "Home") {
        next = tabs[0];
      } else if (event.key === "End") {
        next = tabs[tabs.length - 1];
      }
      if (!next) return;
      event.preventDefault();
      activateTab(next, true);
    });
  });

  // Copy-to-clipboard buttons
  async function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text);
      return;
    }
    const area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    const ok = document.execCommand("copy");
    area.remove();
    if (!ok) throw new Error("copy failed");
  }

  const copyButtons = Array.from(document.querySelectorAll("[data-copy]"));
  if (copyButtons.length) {
    let copyStatus = document.querySelector("[data-copy-status]");
    if (!copyStatus) {
      copyStatus = document.createElement("p");
      copyStatus.className = "sr-only";
      copyStatus.setAttribute("role", "status");
      copyStatus.setAttribute("aria-live", "polite");
      copyStatus.setAttribute("aria-atomic", "true");
      copyStatus.setAttribute("data-copy-status", "");
      document.body.appendChild(copyStatus);
    }
    copyButtons.forEach((button) => {
      const original = button.textContent;
      const label = button.getAttribute("aria-label") || original.trim();
      const description = label.replace(/^Copy\s+/i, "").trim() || "command";
      button.addEventListener("click", async () => {
        const target = button.getAttribute("data-copy-target");
        const source = target ? document.getElementById(target) : button.closest(".command-card")?.querySelector("code");
        if (!source) return;
        try {
          await copyText(source.textContent.trim());
          button.textContent = "Copied";
          copyStatus.textContent = `Copied ${description}.`;
          window.setTimeout(() => {
            button.textContent = original;
          }, 1600);
        } catch {
          const range = document.createRange();
          range.selectNodeContents(source);
          const selection = window.getSelection();
          selection.removeAllRanges();
          selection.addRange(range);
          button.textContent = "Press Ctrl-C";
          copyStatus.textContent = `Copy failed for ${description}; the command text is selected for manual copy.`;
          window.setTimeout(() => {
            button.textContent = original;
          }, 2200);
        }
      });
    });
  }

  // Interactive Smart Tab sandbox
  const smartDemo = document.querySelector("[data-smart-demo]");
  if (smartDemo) {
    const input = smartDemo.querySelector("#smart-demo-input");
    const output = smartDemo.querySelector("#smart-demo-output");
    const status = smartDemo.querySelector("#smart-demo-status");
    const stepButton = smartDemo.querySelector("[data-smart-demo-step]");
    const resetButton = smartDemo.querySelector("[data-smart-demo-reset]");
    const fillButtons = smartDemo.querySelectorAll("[data-smart-demo-fill]");
    const historyEntries = [
      "git checkout main",
      "git checkout -b feature/smart-tab",
      "git status",
      "mpz snapshot --label before-upgrade",
      "mpz restore latest",
      "mpz status"
    ];
    const completionFixtures = {
      "git ch": "checkout · cherry-pick · cherry",
      "mpz s": "status · snapshot"
    };
    let stage = "idle";
    let originalValue = "";
    let originalCursor = 0;
    let trackedCursor = input.value.length;
    const escapeText = (value) =>
      value.replace(/[&<>"']/g, (char) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[char]));
    const idleMessage = "Type a prefix, then activate Simulate Tab twice.";

    function announce(message) {
      if (status) status.textContent = message;
    }

    function rememberCursor() {
      if (typeof input.selectionStart === "number") trackedCursor = input.selectionStart;
    }

    const currentCursor = () => {
      if (document.activeElement === input && typeof input.selectionStart === "number") {
        return input.selectionStart;
      }
      return Math.max(0, Math.min(trackedCursor, input.value.length));
    };

    function setCaret(position) {
      const pos = Math.max(0, Math.min(position, input.value.length));
      input.setSelectionRange(pos, pos);
      trackedCursor = pos;
    }

    function resetDemo(message = idleMessage, shouldAnnounce = false) {
      stage = "idle";
      originalValue = "";
      originalCursor = 0;
      output.innerHTML = `<span class="dim">${escapeText(message)}</span>`;
      if (shouldAnnounce) announce(message);
    }

    function runStep() {
      if (stage === "filled") {
        input.value = originalValue;
        setCaret(originalCursor);
        stage = "completion";
        const key = originalValue.slice(0, originalCursor).trim().toLowerCase();
        const candidates = completionFixtures[key] || "no demo completions for this prefix";
        output.innerHTML =
          `<span class="dim">Tab 2 · completion</span>\n` +
          `<span class="completion-line">${escapeText(candidates)}</span>\n` +
          `<span class="ok-line">✓ prefix restored · cursor preserved · completion opens</span>`;
        announce(`Tab 2 completion: ${candidates}. Prefix restored and cursor preserved.`);
        return;
      }
      if (stage === "completion") {
        resetDemo("Completion closed. Edit the prefix or press Reset to try again.", true);
        return;
      }
      const cursor = currentCursor();
      const prefix = input.value.slice(0, cursor);
      if (!prefix.trim()) {
        resetDemo("Type a prefix first — try git ch or mpz s.", true);
        return;
      }
      const match = historyEntries.find((entry) => entry.startsWith(prefix));
      if (!match) {
        resetDemo(`No history entry starts with "${prefix}" — try git ch or mpz s.`, true);
        return;
      }
      originalValue = input.value;
      originalCursor = cursor;
      input.value = match;
      setCaret(match.length);
      stage = "filled";
      output.innerHTML =
        `<span class="dim">Tab 1 · history</span>\n` +
        `<span class="completion-line">${escapeText(match)}</span>\n` +
        `<span class="ok-line">✓ newest matching history entry filled · cursor at end</span>`;
      announce(`Tab 1 history filled: ${match}. Press Tab again to restore your prefix.`);
    }

    input.addEventListener("input", () => {
      rememberCursor();
      resetDemo("Edited buffer — next Simulate Tab starts fresh from your prefix.");
    });
    input.addEventListener("keyup", rememberCursor);
    input.addEventListener("click", rememberCursor);
    input.addEventListener("select", rememberCursor);
    input.addEventListener("focus", rememberCursor);
    input.addEventListener("keydown", (event) => {
      if (event.key === "Enter") {
        event.preventDefault();
        runStep();
      }
    });
    stepButton.addEventListener("click", runStep);
    resetButton.addEventListener("click", () => {
      input.value = "git ch";
      setCaret(input.value.length);
      resetDemo();
      announce("Reset. Type a prefix, then activate Simulate Tab twice.");
      input.focus();
    });
    fillButtons.forEach((button) => {
      button.addEventListener("click", () => {
        input.value = button.getAttribute("data-smart-demo-fill") || "";
        setCaret(input.value.length);
        resetDemo("Prefix loaded — activate Simulate Tab twice.", true);
        input.focus();
      });
    });
  }
})();
