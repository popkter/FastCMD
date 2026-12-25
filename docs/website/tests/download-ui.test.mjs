import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";

const home = await readFile(new URL("../index.html", import.meta.url), "utf8");
const guide = await readFile(new URL("../guide.html", import.meta.url), "utf8");
const source = await readFile(new URL("../download.js", import.meta.url), "utf8");
const names = {
  bundled: "FastCmd-windows-x64-Setup.exe",
  clean: "FastCmd-windows-x64-Clean-Setup.exe",
  portable: "FastCmd-windows-x64-Portable.zip"
};
class Element {
  attrs = new Map();
  handlers = new Map();
  children = new Map();
  textContent = "";
  setAttribute(key, value) { this.attrs.set(key, value); }
  getAttribute(key) { return this.attrs.get(key); }
  removeAttribute(key) { this.attrs.delete(key); }
  addEventListener(key, fn) { this.handlers.set(key, fn); }
  querySelector(key) { return this.children.get(key); }
  click() { return this.handlers.get("click")?.({ preventDefault() {} }); }
}
function mount(protocol, fetcher) {
  const cards = Object.entries(names).map(([edition, filename]) => {
    const card = new Element();
    card.dataset = { edition };
    for (const selector of ["[data-download]", "[data-checksum]", ".checksum-panel",
      "[data-checksum-value]", "[data-copy-checksum]", "[data-checksum-status]",
      "[data-edition-size]", "[data-edition-version]"]) card.children.set(selector, new Element());
    card.querySelector("[data-download]").download = filename;
    card.querySelector("[data-download]").setAttribute("aria-disabled", "true");
    card.querySelector("[data-checksum]").disabled = true;
    card.querySelector(".checksum-panel").hidden = true;
    return card;
  });
  const elements = new Map(["#release-status", "#release-version", "#release-date", ".download-fallback"]
    .map(selector => [selector, new Element()]));
  let copied;
  runInNewContext(source, {
    document: { querySelectorAll: () => cards, querySelector: selector => elements.get(selector) },
    location: { protocol }, fetch: fetcher,
    navigator: { clipboard: { writeText: async value => { copied = value; } } }
  });
  return { cards, elements, copied: () => copied };
}
const tick = () => new Promise(resolve => setImmediate(resolve));

test("file preview never fetches; static HTTP failure offers fallback", async () => {
  const local = mount("file:", () => assert.fail("file preview must not fetch"));
  assert.equal(local.elements.get(".download-fallback").open, true);
  assert.match(local.elements.get("#release-status").textContent, /download-proxy\.mjs/);
  const staticSite = mount("https:", async () => new Response("Not found", { status: 404 }));
  await tick();
  assert.equal(staticSite.elements.get(".download-fallback").open, true);
  assert.match(staticSite.elements.get("#release-status").textContent, /备用通道/);
  assert.doesNotMatch(staticSite.elements.get("#release-status").textContent, /download-proxy|Cloudflare/);
  assert.equal(staticSite.cards[0].querySelector("[data-download]").getAttribute("aria-disabled"), "true");
});

test("metadata, available editions, SHA-256 display and clipboard", async () => {
  const checksum = "a".repeat(64);
  const ui = mount("https:", async path => {
    if (path === "/api/release") return new Response(JSON.stringify({
      version: "2.0.0-alpha.1", publishedAt: "2026-12-01T00:00:00Z", prerelease: true,
      editions: { bundled: { size: 148 * 1024 ** 2, name: names.bundled } }
    }));
    assert.equal(path, "/downloads/latest/bundled.sha256");
    return new Response(checksum + "  " + names.bundled + "\n");
  });
  await tick();
  const bundled = ui.cards[0];
  assert.match(ui.elements.get("#release-version").textContent, /2\.0\.0-alpha\.1/);
  assert.equal(bundled.querySelector("[data-edition-size]").textContent, "148 MB");
  assert.match(bundled.querySelector("[data-edition-version]").textContent, /2026/);
  assert.equal(bundled.querySelector("[data-download]").getAttribute("aria-disabled"), undefined);
  assert.equal(ui.cards[1].querySelector("[data-edition-size]").textContent, "本次未发布");
  await bundled.querySelector("[data-checksum]").click();
  assert.equal(bundled.querySelector("[data-checksum-value]").textContent, checksum);
  await bundled.querySelector("[data-copy-checksum]").click();
  assert.equal(ui.copied(), checksum);
  await bundled.querySelector("[data-checksum]").click();
  assert.equal(bundled.querySelector(".checksum-panel").hidden, true);
});

test("slim homepage preserves all three same-origin download cards and guide links", () => {
  const download = home.match(/<section\b[^>]*id="download"[^>]*>(.*?)<\/section>/s)[1];
  assert.match(download, /下载 FastCMD（本站直连）/);
  for (const [edition, filename] of Object.entries(names)) {
    const card = download.match(new RegExp('<article[^>]*data-edition="' + edition + '"[^>]*>(.*?)</article>', "s"))[1];
    assert.ok(card.includes('href="/downloads/latest/' + edition + '"'));
    assert.ok(card.includes('download="' + filename + '"'));
    assert.match(card, /data-checksum/);
  }
  assert.doesNotMatch(home, /id="(?:playground|videos)"/);
  const install = guide.match(/<section\b[^>]*id="install"[^>]*>(.*?)<\/section>/s)[1];
  assert.equal([...install.matchAll(/href="index.html#download"/g)].length, 3);
});
