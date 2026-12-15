(() => {
  "use strict";
  if (window !== window.top || location.protocol !== "https:" || location.port) return;
  const twitch = /^(?:(?:www|m)\.)?twitch\.tv$/.test(location.hostname);
  if (!twitch && !/^(?:(?:www|m)\.)?youtube\.com$/.test(location.hostname)) return;
  const labels = new Set(["skip ad", "skip ads", "skip advertisement", "広告をスキップ", "広告をスキップする"]);
  if (!twitch) { labels.add("skip"); labels.add("スキップ"); }
  const roots = twitch
    ? '[data-a-target="video-player"],.video-player'
    : ".html5-video-player:is(.ad-showing,.ad-interrupting)";
  const buttons = twitch
    ? '[role="alert"] button:is([aria-labelledby],[aria-label]),button[data-a-target="video-ad-skip-button"]'
    : "button:is(.ytp-skip-ad-button,.ytp-ad-skip-button,.ytp-ad-skip-button-modern)";
  let timer, last, deniedUntil = 0, generation = 0;
  const clean = s => (s || "").trim().replace(/\s+/g, " ").toLowerCase().replace(/^広告\s*を\s*スキップ\s*(する)?$/, "広告をスキップ$1");

  function named(node) {
    const aria = node.getAttribute("aria-label");
    const ids = node.getAttribute("aria-labelledby");
    const names = [aria, node.innerText, node.title].map(clean).filter(Boolean);
    if (ids) {
      const parts = ids.trim().split(/\s+/).map(id => document.getElementById(id));
      if (parts.some(part => !part)) return false;
      names.push(clean(parts.map(part => part.textContent).join(" ")));
    }
    return names.length > 0 && names.every(name => labels.has(name));
  }

  function eligibleControl(node) {
    const root = node.closest(roots);
    if (!root || !root.querySelector("video, .video-render-surface > canvas") ||
        !node.isConnected || node.form || node.matches(":disabled") ||
        node.closest('a, [inert], [hidden], [aria-hidden="true"], [aria-disabled="true"], [role="dialog"], form') ||
        !named(node)) return false;
    for (let el = node; el; el = el.parentElement) {
      const css = getComputedStyle(el);
      if (css.display === "none" || css.visibility !== "visible" || Number(css.opacity) <= 0.05 ||
          css.pointerEvents === "none") return false;
    }
    return true;
  }

  function ready(node) {
    if (!eligibleControl(node)) return false;
    const box = node.getBoundingClientRect();
    if (box.width < 12 || box.height < 12) return false;
    const x = box.left + box.width / 2, y = box.top + box.height / 2;
    if (x < 0 || x >= innerWidth) return false;
    if (y >= 0 && y < innerHeight) return node.contains(document.elementFromPoint(x, y));
    if (twitch || scrollY <= 0 || y >= 0) return false;
    const root = node.closest(roots);
    if (!root) return false;
    const playerBox = root.getBoundingClientRect();
    return playerBox.top <= y && playerBox.bottom >= y && playerBox.left <= x && x <= playerBox.right &&
      [...root.querySelectorAll("video")].some(v => !v.paused && !v.ended && v.readyState >= 2);
  }

  function select() {
    if (document.hidden || document.querySelector('dialog[open],[aria-modal="true"]')) return;
    if (!twitch && !/^\/(?:watch(?:\/|$)|(?:shorts|live|embed|v)\/[^/]+)/.test(location.pathname)) return;
    let found;
    for (const node of document.querySelectorAll(buttons)) {
      if (!ready(node)) continue;
      if (found) return;
      found = node;
    }
    return found;
  }

  async function allowed() {
    let timeout;
    try {
      return (await Promise.race([
        browser.runtime.sendMessage("nagi-video-enabled"),
        new Promise(resolve => { timeout = setTimeout(() => resolve(false), 2000); })
      ])) === true;
    } catch { return false; }
    finally { clearTimeout(timeout); }
  }

  async function tick(ticket) {
    if (ticket !== generation || document.hidden) return;
    const route = location.href;
    try {
      if (performance.now() < deniedUntil) return;
      const node = select();
      if (!node) {
        if (last && (!last.node.isConnected || !last.node.closest(roots) || !eligibleControl(last.node))) {
          last = undefined;
        }
        return;
      }
      const source = node.closest(roots).querySelector("video")?.currentSrc;
      if (last?.node !== node || last.source !== source || last.route !== route) {
        last = { node, source, route, clicks: 0, next: 0 };
      }
      if (last.clicks >= 2 || performance.now() < last.next) return;
      // Ask again immediately before each click. Never act on a stale reply.
      const ok = await allowed();
      if (ticket !== generation || document.hidden) return;
      if (!ok) { deniedUntil = performance.now() + 15000; return; }
      if (route !== location.href || select() !== node ||
          node.closest(roots).querySelector("video")?.currentSrc !== source) return;
      last.next = performance.now() + 1600;
      last.clicks += 1;
      node.click();
    } finally {
      if (ticket === generation && !document.hidden) timer = setTimeout(() => tick(ticket), 800);
    }
  }

  function stop() { ++generation; clearTimeout(timer); }
  function start() {
    stop();
    deniedUntil = 0;
    if (!document.hidden) tick(generation);
  }
  addEventListener("pagehide", stop);
  addEventListener("pageshow", start);
  document.addEventListener("visibilitychange", () => document.hidden ? stop() : start());
  start();
})();
