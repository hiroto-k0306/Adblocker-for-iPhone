/* Safari ignores the app identifier and targets its containing extension. */
"use strict";
const sites = new Set(["twitch.tv", "www.twitch.tv", "m.twitch.tv",
  "youtube.com", "www.youtube.com", "m.youtube.com"]);

async function query(sender) {
  try {
    if (sender.id && sender.id !== browser.runtime.id) return false;
    if (sender.frameId != null && sender.frameId !== 0) return false;
    const url = new URL(sender.url);
    if (url.protocol !== "https:" || url.port || !sites.has(url.hostname)) return false;
    const result = await browser.runtime.sendNativeMessage("application.id",
      { kind: "nagi-video", host: url.hostname });
    return result?.enabled === true;
  } catch { return false; }
}

browser.runtime.onMessage.addListener((message, sender) => {
  if (message === "nagi-video-enabled") return query(sender);
});
