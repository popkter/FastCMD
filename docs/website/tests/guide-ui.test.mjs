import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";

const html = await readFile(new URL("../guide.html", import.meta.url), "utf8");
const script = await readFile(new URL("../guide.js", import.meta.url), "utf8");

class Element {
  handlers = new Map();
  attrs = new Map();
  children = new Map();
  textContent = "";
  value = "";
  hidden = false;
  open = false;
  focused = false;
  querySelector(key) { return this.children.get(key); }
  setAttribute(key, value) { this.attrs.set(key, value); }
  removeAttribute(key) { this.attrs.delete(key); }
  addEventListener(key, listener) { this.handlers.set(key, listener); }
  fire(key, event = {}) { return this.handlers.get(key)?.(event); }
  getBoundingClientRect() { return { top: 0, left: 0, right: 100, bottom: 100 }; }
  scrollIntoView() { this.scrolled = true; }
  focus() { this.focused = true; }
}
function mount() {
  const window = new Element();
  window.location = { hash: "" };
  const toc = html.match(/<nav class="guide-toc"[^>]*>(.*?)<\/nav>/s)[1];
  const links = [...toc.matchAll(/href="(#[^"]+)"/g)].map(match => Object.assign(new Element(), { hash: match[1] }));
  const ids = new Map(links.map(link => [link.hash.slice(1), new Element()]));
  const catalog = new Element();
  const featureMarkup = html.match(/<div class="feature-list" id="feature-list">(.*?)<\/div>/s)[1];
  const features = [...featureMarkup.matchAll(/<details id="([^"]+)">(.*?)<\/details>/gs)].map(match => {
    const node = Object.assign(new Element(), { textContent: match[2].replace(/<[^>]+>/g, "") });
    ids.set(match[1], node);
    return node;
  });
  catalog.querySelectorAll = () => features;
  const screenshots = [...html.matchAll(/<a class="screenshot-link" href="([^"]+)" data-screenshot[^>]*>\s*<img src="([^"]+)" width="(\d+)" height="(\d+)" alt="([^"]+)"/g)].map(match => {
    const link = Object.assign(new Element(), { href: match[1] });
    link.children.set("img", { src: match[2], width: Number(match[3]), height: Number(match[4]), alt: match[5] });
    return link;
  });
  const dialog = new Element();
  dialog.showModal = () => { dialog.open = true; };
  dialog.close = () => { dialog.open = false; dialog.fire("close"); };
  const title = new Element(), image = new Element(), original = new Element(), close = new Element();
  dialog.children = new Map([["img", image], ["#screenshot-title", title], ["[data-screenshot-original]", original], ["[data-screenshot-close]", close]]);
  const search = new Element(), count = new Element(), tools = new Element();
  tools.hidden = true;
  const classes = new Set();
  const selectors = new Map([["#feature-list", catalog], ["#feature-search", search], ["#result-count", count], [".catalog-tools", tools], [".screenshot-dialog", dialog]]);
  const document = {
    querySelector: key => selectors.get(key),
    querySelectorAll: key => key === ".guide-toc a" ? links : screenshots,
    getElementById: key => ids.get(key),
    documentElement: { classList: { add: value => classes.add(value), remove: value => classes.delete(value) } }
  };
  runInNewContext(script, { document, window });
  return { window, features, search, count, tools, screenshots, dialog, image, title, original, close, classes, ids };
}

test("feature catalog starts collapsed, searches and reveals deep links", () => {
  const { window, features, search, count, tools, ids } = mount();
  assert.equal(tools.hidden, false);
  assert.ok(features.every(feature => !feature.open && !feature.hidden));
  search.value = "Python Doctor";
  search.fire("input");
  assert.equal(features.filter(feature => !feature.hidden).length, 1);
  assert.equal(count.textContent, "1 项功能");
  for (const [term, target] of [["ffmpeg", "feature-runtime"], ["Ctrl+Alt+K", "launcher"], ["播放列表", "feature-video"]]) {
    search.value = term;
    search.fire("input");
    assert.equal(ids.get(target).hidden, false, term);
    assert.ok(features.some(feature => feature.hidden), term);
  }
  search.value = "not-a-feature";
  search.fire("input");
  assert.ok(features.every(feature => feature.hidden));
  window.location.hash = "#launcher";
  window.fire("hashchange");
  assert.equal(search.value, "");
  assert.equal(ids.get("launcher").open, true);
  assert.equal(ids.get("launcher").hidden, false);
});

test("five focus thumbnails open their original full-window screenshots and restore focus on close", () => {
  const { screenshots, dialog, image, title, original, close, classes } = mount();
  const expected = [
    ["terminal-run", 660, 330],
    ["terminal-add-script", 600, 420],
    ["editor-param", 744, 690],
    ["form-default", 760, 280],
    ["console-output", 680, 284]
  ];
  assert.equal(screenshots.length, expected.length);
  for (const [index, link] of screenshots.entries()) {
    const [name, width, height] = expected[index];
    const thumbnail = link.querySelector("img");
    assert.equal(link.href, `assets/screenshots/${name}.jpg`);
    assert.equal(thumbnail.src, `assets/screenshots/${name}-focus.jpg`);
    assert.deepEqual([thumbnail.width, thumbnail.height], [width, height]);
    let prevented = false;
    link.fire("click", { preventDefault() { prevented = true; } });
    assert.equal(prevented, true);
    assert.equal(dialog.open, true);
    assert.equal(image.src, link.href);
    assert.notEqual(image.src, thumbnail.src);
    assert.equal(image.alt, link.querySelector("img").alt);
    assert.equal(title.textContent, image.alt);
    assert.equal(original.href, link.href);
    assert.ok(classes.has("screenshot-open"));
    close.fire("click");
    assert.equal(dialog.open, false);
    assert.equal(classes.has("screenshot-open"), false);
    assert.equal(link.focused, true);
  }
  screenshots[0].fire("click", { preventDefault() {} });
  dialog.fire("click", { target: dialog, clientX: -1, clientY: 50 });
  assert.equal(dialog.open, false);
  screenshots[0].fire("click", { ctrlKey: true, preventDefault() { assert.fail("modified click should retain native link behavior"); } });
  assert.equal(dialog.open, false);
});
