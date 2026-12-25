import { createServer } from "node:http";
import { createReadStream } from "node:fs";
import { realpath, stat } from "node:fs/promises";
import { resolve, relative, isAbsolute, extname, sep } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { createReleaseProxy, allowedAsset, allowedTag } from "../functions/_lib/release-proxy.js";

const root = fileURLToPath(new URL("../", import.meta.url));
const manualName = "FastCmd-用户手册.html";
const types = {
  ".html": "text/html; charset=utf-8", ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8", ".png": "image/png", ".jpg": "image/jpeg", ".webp": "image/webp",
  ".mp4": "video/mp4", ".vtt": "text/vtt; charset=utf-8", ".zip": "application/zip"
};
const inside = (base, file) => {
  const path = relative(base, file);
  return path !== ".." && !path.startsWith(".." + sep) && !isAbsolute(path);
};
function error(res, status) {
  res.writeHead(status, { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" });
  res.end(status === 404 ? "Not found" : status === 403 ? "Forbidden" : status === 405 ? "Method not allowed" : "Service unavailable");
}

async function sendResponse(res, response, method) {
  res.writeHead(response.status, Object.fromEntries(response.headers));
  if (method === "HEAD" || !response.body) {
    await response.body?.cancel();
    res.end();
  } else {
    await pipeline(Readable.fromWeb(response.body), res);
  }
}

async function serveStatic(req, res, pathname, base) {
  // Browsers resolve ../FastCmd-用户手册.html relative to the site root.
  // Redirect only this exact name. The browser carries the chapter fragment.
  if (pathname === "/" + manualName) {
    res.writeHead(302, { Location: "/manual.html" });
    return res.end();
  }
  const page = pathname === "/" ? "/index.html" : pathname;
  // Only public site resources, not deployment files, tests or server code.
  // Screenshot names include both full-window .jpg and hyphenated -focus.jpg variants.
  if (!/^\/[a-zA-Z0-9_-]+\.(?:html|css|js)$/.test(page) &&
      !/^\/assets\/[a-zA-Z0-9_.-]+\.(?:png|jpg|mp4|vtt|zip)$/.test(page) &&
      !/^\/assets\/screenshots\/[a-zA-Z0-9_-]+\.(?:jpg|webp)$/.test(page)) return error(res, 404);
  // The one public document outside the site is an exact file, never a
  // user-supplied path. Reject symlinks that would expose a different file.
  const manual = page === "/manual.html";
  const file = manual ? resolve(base, "..", manualName) : resolve(base, "." + page);
  if (!manual && !inside(base, file)) return error(res, 403);
  let actual, info;
  try {
    actual = await realpath(file);
    if (manual ? relative(file, actual) !== "" : !inside(base, actual)) return error(res, 403);
    info = await stat(actual);
    if (!info.isFile()) return error(res, 404);
  } catch {
    return error(res, 404);
  }
  const headers = {
    "Content-Type": types[extname(file)], "Accept-Ranges": "bytes", "X-Content-Type-Options": "nosniff"
  };
  let start = 0, end = info.size - 1, status = 200;
  if (req.headers.range) {
    const match = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range);
    if (match && (match[1] || match[2])) {
      start = match[1] ? Number(match[1]) : Math.max(0, info.size - Number(match[2]));
      end = match[1] && match[2] ? Math.min(Number(match[2]), info.size - 1) : info.size - 1;
    }
    if (!match || (!match[1] && !match[2]) || start > end || start >= info.size || !Number.isSafeInteger(start) || !Number.isSafeInteger(end)) {
      res.writeHead(416, { ...headers, "Content-Range": "bytes */" + info.size });
      return res.end();
    }
    status = 206;
    headers["Content-Range"] = "bytes " + start + "-" + end + "/" + info.size;
  }
  headers["Content-Length"] = Math.max(0, end - start + 1);
  res.writeHead(status, headers);
  if (req.method === "HEAD" || info.size === 0) return res.end();
  await pipeline(createReadStream(actual, { start, end }), res);
}

export async function createWebsiteServer({ env = process.env, fetcher = fetch } = {}) {
  const base = await realpath(root);
  const proxy = createReleaseProxy({
    repo: env.FASTCMD_GITHUB_REPO || "popkter/FastCMD", token: env.GITHUB_TOKEN, fetcher
  });
  return createServer(async (req, res) => {
    const controller = new AbortController();
    res.on("close", () => { if (!res.writableFinished) controller.abort(); });
    try {
      // Check the raw target before URL normalization can remove dot segments.
      const raw = req.url.split("?")[0];
      // Decode tag segments separately: reject separators and dot segments,
      // while preserving literal percent signs and punctuation in published tags.
      const rawTagMatch = /^\/downloads\/tag\/([^/]+)\/([^/]+)$/.exec(raw);
      let pathname, tag, taggedAsset;
      try {
        pathname = decodeURIComponent(raw);
        if (rawTagMatch) {
          tag = decodeURIComponent(rawTagMatch[1]);
          taggedAsset = decodeURIComponent(rawTagMatch[2]);
        }
      } catch { return error(res, rawTagMatch ? 404 : 403); }
      if (rawTagMatch && (!allowedTag(tag) || !allowedAsset(taggedAsset))) return error(res, 404);
      if (!rawTagMatch && (!pathname.startsWith("/") || pathname.startsWith("//") ||
          /[\\:%\x00-\x1f\x7f]/.test(pathname) || pathname.split("/").some(part => part === ".." || part === "."))) {
        return error(res, 403);
      }
      if (!["GET", "HEAD"].includes(req.method)) return error(res, 405);
      const assetMatch = /^\/downloads\/latest\/([^/]+)$/.exec(pathname);
      if (pathname === "/api/release" || pathname === "/api/releases" || assetMatch || rawTagMatch) {
        if (assetMatch && !allowedAsset(assetMatch[1])) return error(res, 404);
        const request = new Request("http://localhost" + raw, {
          method: req.method, headers: req.headers, signal: controller.signal
        });
        const response = rawTagMatch ? await proxy.downloadTag(request, tag, taggedAsset)
          : assetMatch ? await proxy.download(request, assetMatch[1])
          : pathname === "/api/releases" ? await proxy.releases(request) : await proxy.release(request);
        await sendResponse(res, response, req.method);
      } else {
        await serveStatic(req, res, pathname, base);
      }
    } catch {
      if (!res.headersSent && !res.destroyed) error(res, 502);
      else res.destroy();
    }
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const host = process.env.HOST || "127.0.0.1";
  const port = Number(process.env.PORT || 8080);
  const server = await createWebsiteServer();
  server.listen(port, host, () => console.log("FastCMD website: http://" + host + ":" + server.address().port));
}
