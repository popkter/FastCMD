import { test } from "node:test";
import assert from "node:assert/strict";
import { request as httpRequest } from "node:http";
import { once } from "node:events";
import { createWebsiteServer } from "../server/download-proxy.mjs";
import { createReleaseProxy } from "../functions/_lib/release-proxy.js";
import { onRequest as pagesRelease } from "../functions/api/release.js";
import { onRequest as pagesDownload } from "../functions/downloads/latest/[asset].js";

const names = ["FastCmd-windows-x64-Setup.exe", "FastCmd-windows-x64-Clean-Setup.exe", "FastCmd-windows-x64-Portable.zip"];
const release = {
  tag_name: "v2.0.0-alpha.1", published_at: "2026-12-01T00:00:00Z", prerelease: true,
  draft: false, assets: names.flatMap(name => [{ name, size: 148 * 1024 ** 2 }, { name: name + ".sha256", size: 100 }])
};
const releases = [ { ...release, tag_name: "v99", draft: true }, release ];
const api = "https://api.github.com/repos/popkter/FastCMD/releases";
const url = "https://github.com/popkter/FastCMD/releases/download/" + release.tag_name + "/" + names[0];
const cdn = "https://release-assets.githubusercontent.com/mock";

test("Node serves public site, validates paths, proxies metadata and streams bytes", async t => {
  let calls = 0, finishStream;
  const callsByMethod = [];
  const fetcher = async (input, init) => {
    if (input === api) {
      calls++;
      assert.equal(init.headers.get("Authorization"), "Bearer mock-token");
      return new Response(JSON.stringify(releases));
    }
    assert.equal(init.redirect, "manual");
    assert.equal(init.headers.has("Authorization"), false);
    callsByMethod.push([input, init.method, init.headers.get("Range"), init.headers.get("If-Range")]);
    if (input === url) return new Response(null, { status: 302, headers: { Location: cdn } });
    if (input === cdn) {
      const range = init.headers.get("Range");
      if (range === "bytes=100-") return new Response(null, { status: 416, headers: { "Content-Range": "bytes */6" } });
      const headers = { "Content-Length": range ? "3" : "6", "Accept-Ranges": "bytes", ETag: '"mock"' };
      if (range) headers["Content-Range"] = "bytes 1-3/6";
      if (init.method === "HEAD") return new Response(null, { headers });
      if (range) return new Response("bcd", { status: 206, headers });
      const body = new ReadableStream({
        start(controller) {
          controller.enqueue(new TextEncoder().encode("abc"));
          finishStream = () => { controller.enqueue(new TextEncoder().encode("def")); controller.close(); };
        }
      });
      return new Response(body, { headers });
    }
    if (input === url + ".sha256") return new Response("a".repeat(64) + "  " + names[0] + "\n", {
      headers: { "Content-Length": String(67 + names[0].length) }
    });
    assert.fail("Unexpected upstream " + input);
  };
  const server = await createWebsiteServer({ env: { GITHUB_TOKEN: "mock-token" }, fetcher });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => { server.closeAllConnections(); server.close(); });
  const origin = "http://127.0.0.1:" + server.address().port;
  const page = await fetch(origin + "/");
  assert.equal(page.status, 200);
  const home = await page.text();
  assert.match(home, /FastCMD/);
  for (const path of ["/index.html", "/parameters.html", "/guide.html", "/parameters.js", "/parameters-visual.css"]) {
    const response = await fetch(origin + path, { method: "HEAD" });
    assert.equal(response.status, 200, path);
    assert.ok(Number(response.headers.get("Content-Length")) > 0, path);
  }
  for (const path of ["quick-start.html", "scripts.html", "terminal.html", "settings.html", "troubleshooting.html", "android.html", "media.html", "styles.css", "guides-product.css"]) {
    assert.equal((await fetch(origin + "/" + path)).status, 404, path);
  }
  const guide = await (await fetch(origin + "/guide.html")).text();
  assert.doesNotMatch(guide, /<video\b|data-tour-trigger|tour-dialog/);
  for (const name of ["terminal-run", "terminal-add-script", "editor-param", "form-default", "console-output"]) {
    const base = "/assets/screenshots/" + name;
    assert.ok(guide.includes('href="' + base.slice(1) + '.jpg"'));
    assert.ok(guide.includes('src="' + base.slice(1) + '-focus.jpg"'));
    for (const suffix of [".jpg", "-focus.jpg"]) {
      const path = base + suffix;
      const response = await fetch(origin + path);
      assert.equal(response.status, 200, path);
      assert.match(response.headers.get("Content-Type"), /image\/jpeg/);
      const bytes = new Uint8Array(await response.arrayBuffer());
      assert.ok(bytes.length > 10240, path);
      assert.deepEqual([...bytes.slice(0, 2)], [255, 216], path);
      const head = await fetch(origin + path, { method: "HEAD" });
      assert.equal(head.status, 200, path);
      assert.equal(Number(head.headers.get("Content-Length")), bytes.length, path);
    }
  }
  const shareSteps = home.match(/<div class="compare-share-steps">(.*?)<\/div>/s)[1];
  const expectedSteps = [
    ["share-clipboard-focus.jpg", "688", "240", "01 一键分享 · 自动剥离默认值"],
    ["import-script-focus.jpg", "710", "215", "02 同事导入 · 敏感参数留空待填"]
  ];
  assert.deepEqual([...shareSteps.matchAll(/<img src="assets\/screenshots\/([^"]+)" width="(\d+)" height="(\d+)"[^>]*>\s*<figcaption>(.*?)<\/figcaption>/g)].map(match => match.slice(1)), expectedSteps);
  for (const [name] of expectedSteps) {
    const path = "/assets/screenshots/" + name;
    const response = await fetch(origin + path);
    assert.equal(response.status, 200, path);
    assert.match(response.headers.get("Content-Type"), /image\/jpeg/);
    const bytes = new Uint8Array(await response.arrayBuffer());
    assert.ok(bytes.length > 10240, path);
    assert.deepEqual([...bytes.slice(0, 2)], [255, 216], path);
    const head = await fetch(origin + path, { method: "HEAD" });
    assert.equal(head.status, 200, path);
    assert.equal(Number(head.headers.get("Content-Length")), bytes.length, path);
  }
  for (const name of ["raw-share.jpg", "raw-import.png"]) {
    assert.equal((await fetch(origin + "/assets/screenshots/" + name)).status, 404, name);
  }
  const video = await fetch(origin + "/assets/script-tour.mp4", { headers: { Range: "bytes=0-9" } });
  assert.equal(video.status, 206);
  assert.equal((await video.arrayBuffer()).byteLength, 10);
  for (const path of ["/downloads/latest/evil", "/downloads/latest/constructor", "/downloads/latest/__proto__", "/server/download-proxy.mjs", "/functions/_lib/release-proxy.js"]) {
    assert.equal((await fetch(origin + path)).status, 404, path);
  }
  // Raw HTTP request avoids client URL dot-segment normalization.
  for (const path of ["/../Cargo.toml", "/assets/%2e%2e/index.html", "/assets/..%5cindex.html", "/%252e%252e/index.html"]) {
    const status = await new Promise((resolve, reject) => {
      const req = httpRequest(origin, { path }, res => { res.resume(); resolve(res.statusCode); });
      req.on("error", reject); req.end();
    });
    assert.ok([403, 404].includes(status), path);
  }
  assert.equal(calls, 0);
  const metadata = await (await fetch(origin + "/api/release")).json();
  assert.equal(metadata.version, "2.0.0-alpha.1");
  assert.equal(metadata.prerelease, true);
  assert.deepEqual(Object.keys(metadata.editions), ["bundled", "clean", "portable"]);
  assert.equal(metadata.editions.bundled.size, 148 * 1024 ** 2);
  assert.equal(metadata.editions.bundled.downloadUrl, "/downloads/latest/bundled");
  assert.equal(metadata.editions.bundled.sha256Url, "/downloads/latest/bundled.sha256");
  const signal = AbortSignal.timeout(5000);
  const binary = await fetch(origin + "/downloads/latest/bundled", { signal });
  assert.equal(binary.status, 200);
  assert.equal(binary.headers.get("Content-Disposition"), 'attachment; filename="' + names[0] + '"');
  assert.equal(binary.headers.get("Content-Length"), "6");
  const reader = binary.body.getReader();
  const first = await reader.read();
  assert.equal(new TextDecoder().decode(first.value), "abc");
  // Client got the first bytes while upstream is still open.
  finishStream();
  assert.equal(new TextDecoder().decode((await reader.read()).value), "def");
  assert.equal((await reader.read()).done, true);
  const partial = await fetch(origin + "/downloads/latest/bundled", { headers: { Range: "bytes=1-3", "If-Range": '"mock"' } });
  assert.equal(partial.status, 206);
  assert.equal(partial.headers.get("Content-Range"), "bytes 1-3/6");
  assert.equal(partial.headers.get("Accept-Ranges"), "bytes");
  assert.equal(partial.headers.get("ETag"), '"mock"');
  assert.equal(await partial.text(), "bcd");
  assert.ok(callsByMethod.some(row => row[0] === cdn && row[2] === "bytes=1-3" && row[3] === '"mock"'));
  const head = await fetch(origin + "/downloads/latest/bundled", { method: "HEAD" });
  assert.equal(head.status, 200);
  assert.equal(head.headers.get("Content-Length"), "6");
  assert.equal(await head.text(), "");
  assert.equal((await fetch(origin + "/downloads/latest/bundled", { headers: { Range: "bytes=100-" } })).status, 416);
  const checksum = await fetch(origin + "/downloads/latest/bundled.sha256");
  assert.equal(checksum.headers.get("Content-Disposition"), 'attachment; filename="' + names[0] + '.sha256"');
  assert.equal(await checksum.text(), "a".repeat(64) + "  " + names[0] + "\n");
  assert.equal(calls, 1);
});

test("shared release TTL, partial editions, and strict redirect hosts", async () => {
  let time = 0, calls = 0;
  const proxy = createReleaseProxy({
    now: () => time,
    fetcher: async input => {
      if (input === api) {
        calls++;
        return new Response(JSON.stringify([{ ...release, assets: release.assets.slice(0, 2) }]));
      }
      assert.equal(input, url);
      return new Response(null, { status: 302, headers: { Location: "https://example.com/asset" } });
    }
  });
  const req = new Request("https://fastcmd.example/api/release");
  const responses = await Promise.all([proxy.release(req), proxy.release(req)]);
  assert.equal(calls, 1);
  assert.deepEqual(Object.keys((await responses[0].json()).editions), ["bundled"]);
  assert.equal((await proxy.download(req, "clean")).status, 404);
  assert.equal((await proxy.download(req, "evil")).status, 404);
  assert.equal((await proxy.download(req, "bundled")).status, 502);
  time = 299999;
  await proxy.release(req);
  assert.equal(calls, 1);
  time = 300000;
  await proxy.release(req);
  assert.equal(calls, 2);
});

test("Pages handlers share cache and restrict all six asset routes", async t => {
  const previous = globalThis.fetch;
  t.after(() => { globalThis.fetch = previous; });
  let calls = 0;
  globalThis.fetch = async (input, init) => {
    if (input === api) {
      calls++;
      return new Response(JSON.stringify(releases));
    }
    const name = names.flatMap(n => [n, n + ".sha256"]).find(n => input.endsWith("/" + n));
    assert.ok(name);
    return new Response(init.method === "HEAD" ? null : name);
  };
  const env = {};
  const request = new Request("https://fastcmd.example/api/release");
  assert.equal((await pagesRelease({ request, env })).status, 200);
  for (const [i, key] of ["bundled", "clean", "portable"].entries()) {
    for (const suffix of ["", ".sha256"]) {
      const asset = key + suffix;
      const response = await pagesDownload({ request, env, params: { asset } });
      assert.equal(response.status, 200);
      assert.equal(response.headers.get("Content-Disposition"), 'attachment; filename="' + names[i] + suffix + '"');
      assert.equal(await response.text(), names[i] + suffix);
    }
  }
  assert.equal((await pagesDownload({ request, env, params: { asset: "evil" } })).status, 404);
  const head = new Request("https://fastcmd.example/downloads/latest/bundled", { method: "HEAD" });
  assert.equal((await pagesDownload({ request: head, env, params: { asset: "bundled" } })).body, null);
  assert.equal(calls, 1);
});
