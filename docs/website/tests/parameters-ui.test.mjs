import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";

// HTML parsing normalizes source line endings before creating text nodes.
const html = (await readFile(new URL("../parameters.html", import.meta.url), "utf8")).replace(/\r\n?/g, "\n");
const script = await readFile(new URL("../parameters.js", import.meta.url), "utf8");
const unescape = text => text.replace(/&#39;/g, "'").replace(/&quot;/g, '"').replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">");
const attributes = text => Object.fromEntries([...text.matchAll(/([\w-]+)(?:="([^"]*)")?/g)].map(m => [m[1], unescape(m[2] ?? "")]));

// Minimal DOM adapter, built from the real page markup (no duplicated parameter defaults).
class Element {
  constructor(attrs = {}, text = "", tag = "") {
    this.attrs = attrs;
    this.dataset = Object.fromEntries(Object.entries(attrs).filter(([key]) => key.startsWith("data-")).map(([key, value]) => [key.slice(5).replace(/-([a-z])/g, (_, c) => c.toUpperCase()), value]));
    this.textContent = unescape(text);
    this.type = attrs.type ?? tag;
    this.value = attrs.value ?? (tag === "textarea" ? this.textContent : "");
    this.checked = "checked" in attrs;
    this.required = "required" in attrs;
    this.hidden = "hidden" in attrs;
    this.disabled = "disabled" in attrs;
    this.tabIndex = Number(attrs.tabindex ?? 0);
    this.validity = { badInput: false };
    this.children = [];
    this.handlers = new Map();
    this.classList = { toggle() {} };
    if (tag === "select") {
      this.options = [...text.matchAll(/<option([^>]*)>(.*?)<\/option>/gs)].map(m => new Element(attributes(m[1]), m[2], "option"));
      this.value = this.options[0].value;
    }
    this.initial = { value: this.value, checked: this.checked, type: this.type };
  }
  get selectedOptions() { return this.options?.filter(option => option.value === this.value); }
  querySelectorAll(selector) {
    if (selector === "form") return this.children.filter(child => child.type === "form");
    if (selector === ".param-card") return this.children.filter(child => child.attrs.class?.includes("param-card"));
    if (selector.startsWith("#")) return this.children.filter(child => child.attrs.id === selector.slice(1));
    const [, key, value] = /^\[([^=\]]+)(?:="([^"]+)")?\]$/.exec(selector);
    return this.children.filter(child => key in child.attrs && (value === undefined || child.attrs[key] === value));
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0]; }
  addEventListener(event, callback) { this.handlers.set(event, callback); }
  setAttribute(key, value) { this.attrs[key] = value; }
  reset() { for (const child of this.children) Object.assign(child, child.initial); }
  focus() { this.owner.activeElement = this; }
  fire(event, key) {
    if (event === "click" && this.disabled) return;
    return this.handlers.get(event)?.({ key, preventDefault() {} });
  }
}
function mount() {
  const doc = new Element();
  const demos = new Map();
  const starts = [...html.matchAll(/<(article|div) ([^>]*data-demo="([^"]+)"[^>]*)>/g)];
  for (const [index, start] of starts.entries()) {
    const demo = new Element(attributes(start[2]));
    const body = html.slice(start.index + start[0].length, starts[index + 1]?.index ?? html.length);
    const form = new Element({}, "", "form");
    const formSource = body.match(/<form[^>]*>(.*?)<\/form>/s)[1];
    // Each control is selected by the same data-field attribute used in the browser.
    for (const match of formSource.matchAll(/<(input)\b([^>]*data-field="[^"]+"[^>]*)>|<(textarea|select)\b([^>]*data-field="[^"]+"[^>]*)>(.*?)<\/\3>/gs)) {
      form.children.push(new Element(attributes(match[2] ?? match[4]), match[5] ?? "", match[1] ?? match[3]));
    }
    demo.children.push(form);
    for (const match of body.matchAll(/<(button|code|mark|span|p)\b([^>]*)>([^<]*?)<\/\1>/gs)) {
      const attrs = attributes(match[2]);
      if (!Object.keys(attrs).some(key => /^data-(template|copy-template|reset|value|error|state|label|step|pick|secret-toggle|secret-status|secret-console)$/.test(key))) continue;
      demo.children.push(new Element(attrs, match[3], match[1]));
    }
    demos.set(start[3], demo);
    doc.children.push(demo);
  }
  for (const match of html.matchAll(/<button\b([^>]*)>(.*?)<\/button>/gs)) {
    const attrs = attributes(match[1]);
    if (!["data-part", "data-category", "data-type", "data-prev", "data-next"].some(key => key in attrs)) continue;
    const button = new Element(attrs, match[2]);
    button.owner = doc;
    doc.children.push(button);
  }
  const typeList = new Element({ id: "type-list", "aria-orientation": "vertical" });
  typeList.scrollWidth = typeList.clientWidth = 280;
  doc.children.push(typeList);
  for (const id of ["type-count", "type-position", "part-title", "part-description", "part-example", "part-note", "copy-feedback"]) doc.children.push(new Element({ id }));
  let copied;
  const media = { matches: false, addEventListener(event, callback) { this.onChange = callback; } };
  runInNewContext(script, { document: doc, window: { matchMedia: () => media }, navigator: { clipboard: { writeText: async value => { copied = value; } } }, setTimeout: () => 0, clearTimeout() {} });
  return { doc, demos, media, copied: () => copied };
}
const fields = demo => demo.querySelector("form").children;
const change = (demo, field, value) => {
  const input = fields(demo).find(node => node.dataset.field === field);
  input.value = value;
  demo.querySelector("form").fire("input");
};
const value = (demo, key = "value") => demo.querySelector('[data-value="' + key + '"]').textContent;

function assertActive(doc, name, index, total) {
  const tabs = doc.querySelectorAll("[data-type]");
  const panels = doc.querySelectorAll(".param-card");
  assert.deepEqual(panels.filter(card => !card.hidden).map(card => card.dataset.demo), [name]);
  assert.deepEqual(tabs.filter(tab => tab.attrs["aria-selected"] === "true").map(tab => tab.dataset.type), [name]);
  assert.deepEqual(tabs.filter(tab => tab.tabIndex === 0).map(tab => tab.dataset.type), [name]);
  assert.equal(doc.querySelector("#type-position").textContent, index + " / " + total);
  assert.equal(doc.querySelector("#type-count").textContent, "显示 " + total + " 种控件");
  assert.equal(doc.querySelector("[data-prev]").disabled, index === 1);
  assert.equal(doc.querySelector("[data-next]").disabled, index === total);
}

test("master-detail has ten tabs, one visible panel, and filtered keyboard/pager navigation", () => {
  const { doc, media } = mount();
  const tabs = doc.querySelectorAll("[data-type]");
  const ids = ["text", "multiline", "integer", "number", "boolean", "choice", "radio", "file", "dir", "secret"];
  assert.deepEqual(tabs.map(tab => tab.dataset.type), ids);
  assertActive(doc, "text", 1, 10);
  for (const [index, tab] of tabs.entries()) {
    assert.equal(tab.attrs["aria-controls"], "panel-" + ids[index]);
    tab.fire("click");
    assertActive(doc, ids[index], index + 1, 10);
  }
  doc.querySelector("[data-prev]").fire("click");
  assertActive(doc, "dir", 9, 10);
  doc.querySelector("[data-next]").fire("click");
  assertActive(doc, "secret", 10, 10);
  const filter = name => doc.querySelector('[data-category="' + name + '"]').fire("click");
  filter("path");
  assert.deepEqual(tabs.filter(tab => !tab.hidden).map(tab => tab.dataset.type), ids.slice(7));
  assertActive(doc, "secret", 3, 3);
  tabs[9].fire("keydown", "ArrowDown");
  assertActive(doc, "file", 1, 3);
  assert.equal(doc.activeElement, tabs[7]);
  tabs[7].fire("keydown", "ArrowUp");
  assertActive(doc, "secret", 3, 3);
  filter("choice");
  assertActive(doc, "boolean", 1, 3);
  doc.querySelector("[data-next]").fire("click");
  assertActive(doc, "choice", 2, 3);
  tabs[5].fire("keydown", "End");
  assertActive(doc, "radio", 3, 3);
  tabs[6].fire("keydown", "Home");
  assertActive(doc, "boolean", 1, 3);
  filter("text");
  assertActive(doc, "text", 1, 4);
  filter("all");
  assertActive(doc, "text", 1, 10);
  assert.ok(tabs.every(tab => !tab.hidden));
  tabs[9].fire("click");
  const list = doc.querySelector("#type-list");
  list.scrollWidth = 1000;
  list.clientWidth = 300;
  list.scrollLeft = 0;
  list.getBoundingClientRect = () => ({ left: 0, right: 300 });
  tabs[9].getBoundingClientRect = () => ({ left: 900, right: 992 });
  tabs[0].getBoundingClientRect = () => ({ left: -700, right: -600 });
  tabs[1].getBoundingClientRect = () => ({ left: 100, right: 200 });
  media.matches = true;
  media.onChange();
  assert.equal(list.attrs["aria-orientation"], "horizontal");
  assert.equal(list.scrollLeft, 700);
  tabs[0].fire("click");
  assert.equal(list.scrollLeft, -8); // Browsers clamp the requested offset to 0.
  tabs[0].fire("keydown", "ArrowRight");
  assertActive(doc, "multiline", 2, 10);
  tabs[1].fire("keydown", "ArrowLeft");
  assertActive(doc, "text", 1, 10);
});

test("all ten controls validate, preserve state, reset and copy", async () => {
  const { doc, demos, copied } = mount();
  const cards = doc.querySelectorAll(".param-card");
  assert.equal(cards.length, 10);
  assertActive(doc, "text", 1, 10);
  assert.deepEqual(cards.map(card => fields(card)[0].type), ["text", "textarea", "number", "number", "checkbox", "select", "radio", "text", "text", "password"]);
  const select = name => doc.querySelector('[data-type="' + name + '"]').fire("click");
  const text = demos.get("text");
  change(text, "value", "小明 <b>");
  assert.equal(value(text), "小明 <b>");
  change(text, "value", "");
  assert.match(text.querySelector("[data-error]").textContent, /必填/);
  text.querySelector("[data-reset]").fire("click");
  assert.equal(value(text), "FastCMD");
  await text.querySelector("[data-copy-template]").fire("click");
  assert.equal(copied(), "${名字@text:FastCMD}");
  const multiline = demos.get("multiline");
  select("multiline");
  change(multiline, "value", "第一行\n第二行");
  assert.equal(value(multiline), "第一行\n第二行");
  const integer = demos.get("integer");
  select("integer");
  integer.querySelector('[data-step="1"]').fire("click");
  assert.equal(value(integer), "4");
  integer.querySelector('[data-step="-1"]').fire("click");
  assert.equal(value(integer), "3");
  change(integer, "value", "1.2");
  assert.match(integer.querySelector("[data-error]").textContent, /整数/);
  const number = demos.get("number");
  select("number");
  change(number, "value", "2.75");
  assert.equal(value(number), "2.75");
  change(number, "value", "1e999");
  assert.match(number.querySelector("[data-error]").textContent, /有效数值/);
  const bool = demos.get("boolean");
  select("boolean");
  fields(bool)[0].checked = false;
  bool.querySelector("form").fire("change");
  assert.equal(value(bool), "false");
  const choice = demos.get("choice");
  select("choice");
  change(choice, "value", "full");
  assert.equal(value(choice), "full");
  assert.equal(choice.querySelector("[data-label]").textContent, "详细");
  const radio = demos.get("radio");
  select("radio");
  fields(radio)[0].checked = false;
  fields(radio)[1].checked = true;
  radio.querySelector("form").fire("change");
  assert.equal(value(radio), "qa");
  assert.equal(radio.querySelector("[data-label]").textContent, "测试");
  for (const [name, first, second] of [["file", "D:\\Project\\config.json", "D:\\Builds\\app-release.apk"], ["dir", "D:\\Logs\\Day1", "D:\\Logs\\Day2"]]) {
    const demo = demos.get(name);
    select(name);
    demo.querySelector("[data-pick]").fire("click");
    assert.equal(value(demo), first);
    demo.querySelector("[data-pick]").fire("click");
    assert.equal(value(demo), second);
    change(demo, "value", "D:\\My Files");
    assert.equal(value(demo), "D:\\My Files");
  }
  const secret = demos.get("secret");
  select("secret");
  change(secret, "value", "private-test-value");
  secret.querySelector("[data-secret-toggle]").fire("click");
  assert.equal(fields(secret)[0].type, "text");
  assert.equal(value(secret), "***");
  assert.equal(secret.querySelector("[data-secret-console]").textContent, "Token 已加载：***");
  change(text, "value", "保留的文字");
  // Revisit every panel; inputs, errors, mappings and masking must be unchanged.
  const retained = ["保留的文字", "第一行\n第二行", "〈无效值〉", "〈无效值〉", "false", "full", "qa", "D:\\My Files", "D:\\My Files", "***"];
  const defaults = ["FastCMD", "第一行说明\n第二行说明", "3", "1.5", "true", "short", "dev", "〈待填写〉", "〈待填写〉", "***"];
  for (const [index, card] of cards.entries()) {
    select(card.dataset.demo);
    assertActive(doc, card.dataset.demo, index + 1, 10);
    assert.equal(value(card), retained[index]);
    await card.querySelector("[data-copy-template]").fire("click");
    assert.equal(copied(), card.querySelector("[data-template]").textContent);
    card.querySelector("[data-reset]").fire("click");
    assert.equal(value(card), defaults[index]);
  }
  assert.equal(fields(secret)[0].type, "password");
  assert.equal(fields(secret)[0].value, "sk-demo-9f2a");
  assert.equal(secret.querySelector("[data-secret-console]").textContent, "Token 已加载：***");
  assert.equal(integer.querySelector("[data-error]").textContent, "");
  assert.equal(number.querySelector("[data-error]").textContent, "");
  assert.equal(choice.querySelector("[data-label]").textContent, "简洁");
  assert.equal(radio.querySelector("[data-label]").textContent, "开发");
  doc.querySelector('[data-part="default"]').fire("click");
  assert.equal(doc.querySelector("#part-example").textContent, "${名字:FastCMD}");
});

test("Var references reuse the same parameter", () => {
  const { demos } = mount();
  const reuse = demos.get("reuse");
  change(reuse, "name", "测试用户");
  assert.deepEqual(reuse.querySelectorAll("[data-value]").map(mark => mark.textContent), ["测试用户", "测试用户"]);
  assert.match(reuse.querySelector("[data-template]").textContent, /^Var name = /);
  assert.match(html, /Var<\/code> 声明行已移除/);
  reuse.querySelector("[data-reset]").fire("click");
  assert.deepEqual(reuse.querySelectorAll("[data-value]").map(mark => mark.textContent), ["FastCMD", "FastCMD"]);
  assert.match(html, /同一个参数多处引用/);
  assert.doesNotMatch(html, /pVal|multi-select/);
});
