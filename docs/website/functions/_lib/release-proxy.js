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
    const candidates = releases.filter(r => !r.draft && typeof r.tag_name === "string" && r.tag_name.length > 0 &&
      r.tag_name !== "." && r.tag_name !== ".." && Number.isFinite(Date.parse(r.published_at)) &&
      Array.isArray(r.assets)).sort((a, b) => Date.parse(b.published_at) - Date.parse(a.published_at));
    for (const release of candidates) {
      const assets = new Set(release.assets.filter(a => a.state === "uploaded" || a.state === undefined).map(a => a.name));
      const editions = {};
      for (const [key, [name, label]] of Object.entries(definitions)) {
        const asset = release.assets.find(a => a.name === name && (a.state === "uploaded" || a.state === undefined));
        if (!asset || !assets.has(name + ".sha256") || !Number.isSafeInteger(asset.size) || asset.size <= 0) continue;
        editions[key] = { name, label, size: asset.size,
          downloadUrl: "/downloads/latest/" + key, sha256Url: "/downloads/latest/" + key + ".sha256" };
      }
      if (Object.keys(editions).length) return {
        tag: release.tag_name, version: release.tag_name.replace(/^v/, ""),
        publishedAt: release.published_at, prerelease: Boolean(release.prerelease), editions
      };
    }
    return null;
  }

  async function latest() {
    if (now() < expires) return cached;
    if (!pending) pending = load().then(value => {
      cached = value;
      expires = now() + TTL;
      return value;
    }).finally(() => { pending = undefined; });
    return pending;
  }

  async function release(request) {
    if (request.method !== "GET") return fail(405, "Method not allowed");
    try {
      const data = await latest();
      return data ? json(data) : fail(404, "No available release");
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
      const name = names.get(key);
      // Construct the URL ourselves, never trust a URL supplied by a client
      // or by an API asset record. No authorization header on asset hosts.
      let url = new URL("https://github.com/" + repo + "/releases/download/" +
        encodeURIComponent(data.tag) + "/" + name);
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
    } catch {
      return fail(502, "Download service unavailable");
    }
  }
  return { release, download };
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
