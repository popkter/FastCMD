// Stage only browser-facing assets; never publish server/test source.
import { mkdir, readdir, copyFile, readFile, writeFile, unlink } from "node:fs/promises";
import { fileURLToPath } from "node:url";

const root = new URL("../", import.meta.url);
const output = new URL(".pages-static/", root);
await mkdir(new URL("assets/", output), { recursive: true });
const publicFile = name => /^[\w-]+\.(html|css|js)$/.test(name) || name === "_routes.json";
// Source links work when index.html is opened from the checkout. Keep the
// standalone manual in the published directory under a stable, portable URL.
const manual = "../FastCmd-用户手册.html";
const sourceFiles = new Set(["manual.html"]);
await copyFile(new URL(manual, root), new URL("manual.html", output));
for (const file of await readdir(root, { withFileTypes: true })) {
  if (file.isFile() && publicFile(file.name)) {
    sourceFiles.add(file.name);
    const source = new URL(file.name, root);
    const target = new URL(file.name, output);
    if (file.name.endsWith(".html")) {
      const html = await readFile(source, "utf8");
      await writeFile(target, html.replaceAll('href="' + manual, 'href="manual.html'));
    } else {
      await copyFile(source, target);
    }
  }
}
// A repeat build must not leave deleted public pages or styles in the deployment.
for (const file of await readdir(output, { withFileTypes: true })) {
  if (file.isFile() && publicFile(file.name) && !sourceFiles.has(file.name)) {
    await unlink(new URL(file.name, output));
  }
}
const assetNames = new Set();
const publicAsset = name => /^[\w.-]+\.(png|jpg|mp4|vtt|zip)$/.test(name);
for (const file of await readdir(new URL("assets/", root), { withFileTypes: true })) {
  if (file.isFile() && publicAsset(file.name)) {
    assetNames.add(file.name);
    await copyFile(new URL("assets/" + file.name, root), new URL("assets/" + file.name, output));
  }
}
for (const file of await readdir(new URL("assets/", output), { withFileTypes: true })) {
  if (file.isFile() && publicAsset(file.name) && !assetNames.has(file.name)) {
    await unlink(new URL("assets/" + file.name, output));
  }
}
// Screenshots are public assets too, but live in their own directory.
const screenshots = new URL("assets/screenshots/", root);
const stagedScreenshots = new URL("assets/screenshots/", output);
await mkdir(stagedScreenshots, { recursive: true });
const screenshotNames = new Set();
for (const file of await readdir(screenshots, { withFileTypes: true })) {
  if (file.isFile() && /^[\w-]+\.(?:jpg|webp)$/.test(file.name)) {
    screenshotNames.add(file.name);
    await copyFile(new URL(file.name, screenshots), new URL(file.name, stagedScreenshots));
  }
}
for (const file of await readdir(stagedScreenshots, { withFileTypes: true })) {
  if (file.isFile() && /^[\w-]+\.(?:jpg|webp)$/.test(file.name) && !screenshotNames.has(file.name)) {
    await unlink(new URL(file.name, stagedScreenshots));
  }
}
console.log("Pages static output: " + fileURLToPath(output));
