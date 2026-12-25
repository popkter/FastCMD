import { test } from "node:test";
import assert from "node:assert/strict";
import { request as httpRequest } from "node:http";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { createWebsiteServer } from "../server/download-proxy.mjs";
import { createReleaseProxy } from "../functions/_lib/release-proxy.js";
import { onRequest as pagesRelease } from "../functions/api/release.js";
import { onRequest as pagesReleases } from "../functions/api/releases.js";
import { onRequest as pagesDownload } from "../functions/downloads/latest/[asset].js";
import { onRequest as pagesDownloadTag } from "../functions/downloads/tag/[tag]/[asset].js";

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
  const manual = await readFile(new URL("../../FastCmd-用户手册.html", import.meta.url));
  const manualLink = home.match(/<a href="([^"]+)">用户手册<\/a>/)[1];
  const manualResponse = await fetch(new URL(manualLink, origin));
  assert.equal(manualResponse.url, origin + "/manual.html");
  assert.equal(manualResponse.status, 200);
  assert.match(manualResponse.headers.get("Content-Type"), /text\/html; charset=utf-8/);
  assert.deepEqual(Buffer.from(await manualResponse.arrayBuffer()), manual);
  const manualHead = await fetch(origin + "/manual.html", { method: "HEAD" });
  assert.equal(manualHead.status, 200);
  assert.equal(Number(manualHead.headers.get("Content-Length")), manual.length);
  assert.equal((await manualHead.arrayBuffer()).byteLength, 0);
  for (const path of ["/ARCHITECTURE.md", "/README.md", "/docs/manual.html", "/manual.html.bak"]) {
    assert.equal((await fetch(origin + path)).status, 404, path);
  }
  for (const name of ["script-form", "script-panel", "video-timeline"]) {
    const preview = await fetch(origin + "/assets/screenshots/" + name + ".webp");
    assert.equal(preview.status, 200);
    assert.equal(preview.headers.get("Content-Type"), "image/webp");
    assert.equal(Buffer.from(await preview.arrayBuffer()).toString("ascii", 8, 12), "WEBP");
  }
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
  const list = await (await pagesReleases({ request, env })).json();
  assert.deepEqual(list.map(item => item.tag_name), [release.tag_name]);
  for (const [i, key] of ["bundled", "clean", "portable"].entries()) {
    for (const suffix of ["", ".sha256"]) {
      const asset = key + suffix;
      const response = await pagesDownload({ request, env, params: { asset } });
      assert.equal(response.status, 200);
      assert.equal(response.headers.get("Content-Disposition"), 'attachment; filename="' + names[i] + suffix + '"');
      assert.equal(await response.text(), names[i] + suffix);
      const tagged = await pagesDownloadTag({ request, env, params: { tag: release.tag_name, asset } });
      assert.equal(tagged.status, 200);
      assert.equal(await tagged.text(), names[i] + suffix);
    }
  }
  assert.equal((await pagesDownload({ request, env, params: { asset: "evil" } })).status, 404);
  const head = new Request("https://fastcmd.example/downloads/latest/bundled", { method: "HEAD" });
  assert.equal((await pagesDownload({ request: head, env, params: { asset: "bundled" } })).body, null);
  assert.equal((await pagesDownloadTag({ request: head, env, params: { tag: release.tag_name, asset: "bundled" } })).body, null);
  assert.equal((await pagesDownloadTag({ request, env, params: { tag: "v99", asset: "bundled" } })).status, 404);
  assert.equal(calls, 1);
});

test("OTA releases sanitize metadata and paired assets in publication order", async () => {
  let calls = 0;
  const digest = "sha256:" + "a".repeat(64);
  const stable = { ...release, tag_name: "v2.0.0+官方 %:?#", published_at: "2026-12-02T00:00:00Z",
    prerelease: false, name: "Stable release", body: "Release notes", html_url: "https://evil.example/release",
    assets: [
      { name: names[0], size: 42, digest, state: "uploaded", browser_download_url: "https://evil.example/installer" },
      { name: names[0] + ".sha256", size: 100, digest: 123 },
      { name: names[1], size: 42, state: "new" }, { name: names[1] + ".sha256", size: 100 },
      { name: names[2], size: 42 }, { name: names[2] + ".sha256", size: 100, state: "new" },
      { name: "unexpected.exe", size: 42 }, null
    ] };
  const prerelease = { ...release, name: 123, body: false, html_url: "https://github.com/popkter/FastCMD/releases/tag/preview" };
  const invalid = ["", " ", ".", "..", "a/b", "a\\b", "a\0b", "a\x7fb", "a\x85b", "a\x9fb"]
    .map(tag_name => ({ ...release, tag_name }));
  const proxy = createReleaseProxy({ fetcher: async input => {
    assert.equal(input, api);
    calls++;
    return new Response(JSON.stringify([prerelease, { ...stable, draft: true }, stable, ...invalid,
      { ...release, tag_name: "missing-sidecar", assets: [{ name: names[0], size: 10 }] },
      { ...release, tag_name: "zero-size", assets: [{ name: names[0], size: 0 }, { name: names[0] + ".sha256" }] },
      { ...release, tag_name: "invalid-date", published_at: "never" }, null]));
  } });
  const request = new Request("https://untrusted.example/api/releases", { headers: { Host: "attacker.example" } });
  const response = await proxy.releases(request);
  assert.equal(response.status, 200);
  const list = await response.json();
  assert.equal(list.length, 2);
  assert.deepEqual(list.map(item => [item.tag_name, item.prerelease, item.draft]), [
    [stable.tag_name, false, false], [release.tag_name, true, false]
  ]);
  assert.equal(list[0].name, stable.name);
  assert.equal(list[0].body, stable.body);
  assert.equal(list[0].published_at, stable.published_at);
  assert.equal(list[0].html_url, "https://github.com/popkter/FastCMD/releases/tag/" + encodeURIComponent(stable.tag_name));
  assert.deepEqual(list[0].assets, [
    { name: names[0], browser_download_url: "/downloads/tag/" + encodeURIComponent(stable.tag_name) + "/bundled",
      size: 42, digest, state: "uploaded" },
    { name: names[0] + ".sha256", browser_download_url: "/downloads/tag/" + encodeURIComponent(stable.tag_name) + "/bundled.sha256",
      size: 100, digest: null, state: "uploaded" }
  ]);
  assert.equal(list[1].name, null);
  assert.equal(list[1].body, null);
  assert.equal(list[1].html_url, prerelease.html_url);
  assert.equal(list[1].assets.length, 6);
  assert.deepEqual(Object.keys(list[0].editions), ["bundled"]);
  const latest = await (await proxy.release(request)).json();
  assert.deepEqual(Object.keys(latest), ["tag", "version", "publishedAt", "prerelease", "editions"]);
  assert.equal(latest.tag, stable.tag_name);
  assert.equal(latest.editions.bundled.downloadUrl, "/downloads/latest/bundled");
  assert.equal(calls, 1);
});

test("OTA lists cache empty results, reject other methods, and report upstream failures", async () => {
  let calls = 0;
  const proxy = createReleaseProxy({ fetcher: async () => { calls++; return new Response("[]"); } });
  const request = new Request("https://fastcmd.site/api/releases");
  assert.equal((await proxy.releases(new Request(request, { method: "HEAD" }))).status, 405);
  assert.equal((await proxy.releases(new Request(request, { method: "POST" }))).status, 405);
  assert.equal(calls, 0);
  const response = await proxy.releases(request);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), []);
  assert.equal((await proxy.release(request)).status, 404);
  assert.equal((await proxy.downloadTag(request, "unknown", "bundled")).status, 404);
  assert.equal(calls, 1);
  for (const fetcher of [async () => new Response("unavailable", { status: 503 }),
    async () => new Response("{}"), async () => { throw new Error("offline"); }]) {
    const failed = createReleaseProxy({ fetcher });
    assert.equal((await failed.releases(request)).status, 502);
    assert.equal((await failed.release(request)).status, 502);
  }
});

test("Node tag routes lock multiple releases and stream GET, HEAD, SHA-256 and ranges", async t => {
  const stable = { ...release, tag_name: "v2.0.0+官方 %:?#", prerelease: false, published_at: "2026-12-02T00:00:00Z" };
  const published = [stable, release];
  let calls = 0, downloads = 0;
  const server = await createWebsiteServer({ env: { GITHUB_TOKEN: "tag-test-token" }, fetcher: async (input, init) => {
    if (input === api) {
      calls++;
      assert.equal(init.headers.get("Authorization"), "Bearer tag-test-token");
      return new Response(JSON.stringify([...published, { ...release, tag_name: "draft-only", draft: true }]));
    }
    downloads++;
    assert.equal(init.headers.has("Authorization"), false);
    assert.equal(init.headers.get("Accept-Encoding"), "identity");
    assert.equal(init.redirect, "manual");
    const target = published.flatMap(item => names.flatMap(name => [name, name + ".sha256"])
      .map(name => ({ tag: item.tag_name, name, url: "https://github.com/popkter/FastCMD/releases/download/" + encodeURIComponent(item.tag_name) + "/" + name })))
      .find(item => item.url === input);
    assert.ok(target, input);
    if (init.headers.get("Range") === "bytes=999-") {
      return new Response(null, { status: 416, headers: { "Content-Range": "bytes */6" } });
    }
    if (init.headers.has("Range")) {
      assert.equal(init.headers.get("Range"), "bytes=1-3");
      assert.equal(init.headers.get("If-Range"), '"tag-range"');
      return new Response(init.method === "HEAD" ? null : "bcd", { status: 206,
        headers: { "Content-Length": "3", "Content-Range": "bytes 1-3/6", "Accept-Ranges": "bytes", ETag: '"tag-range"' } });
    }
    const body = target.tag + "/" + target.name;
    return new Response(init.method === "HEAD" ? null : body, { headers: { "Content-Length": String(Buffer.byteLength(body)) } });
  } });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => { server.closeAllConnections(); server.close(); });
  const origin = "http://127.0.0.1:" + server.address().port;
  const list = await (await fetch(origin + "/api/releases")).json();
  assert.deepEqual(list.map(item => item.tag_name), published.map(item => item.tag_name));
  for (const item of published) {
    for (const [i, key] of ["bundled", "clean", "portable"].entries()) {
      for (const suffix of ["", ".sha256"]) {
        const path = "/downloads/tag/" + encodeURIComponent(item.tag_name) + "/" + key + suffix;
        const response = await fetch(origin + path, { headers: { Authorization: "never-forward-this" } });
        assert.equal(response.status, 200);
        assert.equal(await response.text(), item.tag_name + "/" + names[i] + suffix);
        assert.equal(response.headers.get("Content-Disposition"), 'attachment; filename="' + names[i] + suffix + '"');
        const head = await fetch(origin + path, { method: "HEAD" });
        assert.equal(head.status, 200);
        assert.equal(await head.text(), "");
        const headers = { Range: "bytes=1-3", "If-Range": '"tag-range"' };
        const range = await fetch(origin + path, { headers });
        assert.equal(range.status, 206);
        assert.equal(range.headers.get("Content-Range"), "bytes 1-3/6");
        assert.equal(await range.text(), "bcd");
        const rangeHead = await fetch(origin + path, { headers, method: "HEAD" });
        assert.equal(rangeHead.status, 206);
        assert.equal(rangeHead.headers.get("Content-Length"), "3");
        assert.equal(await rangeHead.text(), "");
        const invalidRange = await fetch(origin + path, { headers: { Range: "bytes=999-" } });
        assert.equal(invalidRange.status, 416);
        assert.equal(invalidRange.headers.get("Content-Range"), "bytes */6");
      }
    }
  }
  const beforeInvalid = downloads;
  for (const [tag, asset] of [["unknown", "bundled"], ["draft-only", "bundled"], [release.tag_name, "evil"],
    [release.tag_name, "constructor"], ["..", "bundled"], [".", "bundled"], ["a/b", "bundled"], ["a\\b", "bundled"], ["a\0b", "bundled"]]) {
    const path = "/downloads/tag/" + encodeURIComponent(tag) + "/" + encodeURIComponent(asset);
    const status = await new Promise((resolve, reject) => {
      const req = httpRequest(origin, { path }, res => { res.resume(); resolve(res.statusCode); });
      req.on("error", reject); req.end();
    });
    assert.equal(status, 404, path);
  }
  assert.equal(downloads, beforeInvalid);
  assert.equal((await fetch(origin + "/api/releases", { method: "HEAD" })).status, 405);
  assert.equal((await fetch(origin + "/downloads/tag/" + release.tag_name + "/bundled", { method: "POST" })).status, 405);
  assert.equal((await fetch(origin + "/api/release")).status, 200);
  assert.equal(calls, 1);
});

test("tag downloads share strict redirect and content-encoding safety", async () => {
  const request = new Request("https://fastcmd.site/downloads/tag/" + release.tag_name + "/bundled");
  for (const location of ["https://evil.example/asset", "http://objects.githubusercontent.com/asset",
    "https://user:secret@objects.githubusercontent.com/asset", "https://objects.githubusercontent.com:444/asset"]) {
    let assetCalls = 0;
    const proxy = createReleaseProxy({ fetcher: async input => {
      if (input === api) return new Response(JSON.stringify(releases));
      assetCalls++;
      assert.equal(input, url);
      return new Response(null, { status: 302, headers: { Location: location } });
    } });
    assert.equal((await proxy.downloadTag(request, release.tag_name, "bundled")).status, 502, location);
    assert.equal(assetCalls, 1);
  }
  for (const host of ["objects.githubusercontent.com", "release-assets.githubusercontent.com"]) {
    const proxy = createReleaseProxy({ fetcher: async (input, init) => {
      if (input === api) return new Response(JSON.stringify(releases));
      assert.equal(init.headers.has("Authorization"), false);
      if (input === url) return new Response(null, { status: 302, headers: { Location: "https://" + host + "/asset" } });
      assert.equal(input, "https://" + host + "/asset");
      return new Response("encoded", { headers: { "Content-Encoding": "gzip" } });
    } });
    assert.equal((await proxy.downloadTag(request, release.tag_name, "bundled")).status, 502);
  }
});
