// Shared Fetch API implementation: Cloudflare Pages and Node 18+.
const definitions = Object.freeze({
  bundled: ["FastCmd-windows-x64-Setup.exe", "集成插件版（推荐）"],
  clean: ["FastCmd-windows-x64-Clean-Setup.exe", "纯净安装版"],
  portable: ["FastCmd-windows-x64-Portable.zip", "免安装便携版"]
});
const names = new Map(Object.entries(definitions).flatMap(([key, [name]]) =>
  [[key, name], [key + ".sha256", name + ".sha256"]]));
const TTL = 5 * 60 * 1000;
const redirectHosts = new Set(["objects.githubusercontent.com", "release-assets.githubusercontent.com"]);
const json = (value, status = 200) => new Response(JSON.stringify(value), {
  status, headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" }
});
const fail = (status, message) => json({ error: message }, status);
export const allowedAsset = key => names.has(key);
export const allowedTag = tag => typeof tag === "string" && tag.trim().length > 0 &&
  tag !== "." && tag !== ".." && !/[\/\\\x00-\x1f\x7f-\x9f]/.test(tag);

export function createReleaseProxy({ repo = "popkter/FastCMD", token, fetcher = fetch, now = Date.now } = {}) {
  if (!/^[\w.-]+\/[\w.-]+$/.test(repo) || repo.split("/").some(part => part === "." || part === "..")) {
    throw new Error("Invalid FASTCMD_GITHUB_REPO");
  }
  let cached, expires = 0, pending;

  async function load() {
    const headers = new Headers({
      Accept: "application/vnd.github+json",
      "User-Agent": "FastCMD-website",
      "X-GitHub-Api-Version": "2022-11-28"
    });
    if (token) headers.set("Authorization", "Bearer " + token);
    const response = await fetcher("https://api.github.com/repos/" + repo + "/releases", {
      headers, redirect: "error", signal: AbortSignal.timeout(15000)
    });
    if (!response.ok) {
      await response.body?.cancel();
      throw new Error("Release API unavailable");
    }
    const releases = await response.json();
    if (!Array.isArray(releases)) throw new Error("Invalid release data");
    // A workflow can publish only a subset of editions. Never mix assets
    // from different releases, and skip drafts or unfinished uploads.
    const candidates = releases.filter(r => r && !r.draft && allowedTag(r.tag_name) && Number.isFinite(Date.parse(r.published_at)) &&
      Array.isArray(r.assets)).sort((a, b) => Date.parse(b.published_at) - Date.parse(a.published_at));
    const sanitized = [];
    for (const release of candidates) {
      const uploaded = release.assets.filter(a => a && (a.state === "uploaded" || a.state === undefined));
      const editions = {};
      const assets = [];
      for (const [key, [name, label]] of Object.entries(definitions)) {
        const asset = uploaded.find(a => a.name === name);
        const checksum = uploaded.find(a => a.name === name + ".sha256");
        if (!asset || !checksum || !Number.isSafeInteger(asset.size) || asset.size <= 0) continue;
        editions[key] = { name, label, size: asset.size,
          downloadUrl: "/downloads/latest/" + key, sha256Url: "/downloads/latest/" + key + ".sha256" };
        for (const [item, assetKey] of [[asset, key], [checksum, key + ".sha256"]]) {
          assets.push({ name: item.name,
            browser_download_url: "/downloads/tag/" + encodeURIComponent(release.tag_name) + "/" + assetKey,
            size: Number.isSafeInteger(item.size) && item.size >= 0 ? item.size : 0,
            digest: typeof item.digest === "string" ? item.digest : null, state: "uploaded" });
        }
      }
      if (assets.length) sanitized.push({
        tag_name: release.tag_name,
        name: typeof release.name === "string" ? release.name : null,
        body: typeof release.body === "string" ? release.body : null,
        html_url: typeof release.html_url === "string" && release.html_url.startsWith("https://github.com/")
          ? release.html_url : "https://github.com/" + repo + "/releases/tag/" + encodeURIComponent(release.tag_name),
        published_at: release.published_at, draft: false,
        prerelease: Boolean(release.prerelease), editions, assets
      });
    }
    return sanitized;
  }

  async function releaseList() {
    if (now() < expires) return cached;
    if (!pending) pending = load().then(value => {
      cached = value;
      expires = now() + TTL;
      return value;
    }).finally(() => { pending = undefined; });
    return pending;
  }

  async function latest() {
    return (await releaseList())[0];
  }

  async function release(request) {
    if (request.method !== "GET") return fail(405, "Method not allowed");
    try {
      const data = await latest();
      return data ? json({
        tag: data.tag_name, version: data.tag_name.replace(/^v/, ""),
        publishedAt: data.published_at, prerelease: data.prerelease, editions: data.editions
      }) : fail(404, "No available release");
    } catch {
      return fail(502, "Release service unavailable");
    }
  }

  async function releases(request) {
    if (request.method !== "GET") return fail(405, "Method not allowed");
    try {
      return json(await releaseList());
    } catch {
      return fail(502, "Release service unavailable");
    }
  }

  async function download(request, key) {
    if (!allowedAsset(key)) return fail(404, "Unknown asset");
    if (!["GET", "HEAD"].includes(request.method)) return fail(405, "Method not allowed");
    try {
      const data = await latest();
      if (!data?.editions[key.replace(/\.sha256$/, "")]) return fail(404, "Asset not released");
      return await streamDownload(request, data.tag_name, key);
    } catch {
      return fail(502, "Download service unavailable");
    }
  }

  async function downloadTag(request, tag, key) {
    if (!allowedTag(tag) || !allowedAsset(key)) return fail(404, "Unknown release or asset");
    if (!["GET", "HEAD"].includes(request.method)) return fail(405, "Method not allowed");
    try {
      const data = (await releaseList()).find(release => release.tag_name === tag);
      if (!data?.editions[key.replace(/\.sha256$/, "")]) return fail(404, "Asset not released");
      return await streamDownload(request, data.tag_name, key);
    } catch {
      return fail(502, "Download service unavailable");
    }
  }

  async function streamDownload(request, tag, key) {
    const name = names.get(key);
    // Construct the URL ourselves, never trust a URL supplied by a client
    // or by an API asset record. No authorization header on asset hosts.
    let url = new URL("https://github.com/" + repo + "/releases/download/" +
      encodeURIComponent(tag) + "/" + name);
    const headers = new Headers({ "User-Agent": "FastCMD-website", "Accept-Encoding": "identity" });
    for (const header of ["Range", "If-Range"]) {
      if (request.headers.has(header)) headers.set(header, request.headers.get(header));
    }
    let upstream;
    for (let redirects = 0; redirects <= 5; redirects++) {
      upstream = await fetcher(url.href, {
        method: request.method, headers, redirect: "manual", signal: request.signal
      });
      if (![301, 302, 303, 307, 308].includes(upstream.status)) break;
      const location = upstream.headers.get("Location");
      await upstream.body?.cancel();
      const next = new URL(location || "", url);
      if (!location || next.protocol !== "https:" || next.port || next.username || next.password ||
          !redirectHosts.has(next.hostname) || redirects === 5) throw new Error("Invalid download redirect");
      url = next;
    }
    if (![200, 206, 416].includes(upstream.status)) {
      await upstream.body?.cancel();
      return fail(upstream.status === 404 ? 404 : 502, "Download unavailable");
    }
    if (upstream.headers.get("Content-Encoding") && upstream.headers.get("Content-Encoding") !== "identity") {
      await upstream.body?.cancel();
      return fail(502, "Unexpected upstream encoding");
    }
    const outgoing = new Headers({
      "Content-Type": key.endsWith(".sha256") ? "text/plain; charset=utf-8" : "application/octet-stream",
      "Content-Disposition": 'attachment; filename="' + name + '"',
      "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"
    });
    for (const header of ["Content-Length", "Content-Range", "Accept-Ranges", "ETag", "Last-Modified"]) {
      if (upstream.headers.has(header)) outgoing.set(header, upstream.headers.get(header));
    }
    return new Response(request.method === "HEAD" ? null : upstream.body, { status: upstream.status, headers: outgoing });
  }
  return { release, releases, download, downloadTag };
}

// Reuse the cache within a warm Pages isolate; env configuration is server-only.
let pagesProxy, pagesRepo, pagesToken;
export function proxyForEnv(env) {
  const repo = env.FASTCMD_GITHUB_REPO || "popkter/FastCMD";
  const token = env.GITHUB_TOKEN;
  if (!pagesProxy || repo !== pagesRepo || token !== pagesToken) {
    pagesProxy = createReleaseProxy({ repo, token });
    pagesRepo = repo;
    pagesToken = token;
  }
  return pagesProxy;
}
