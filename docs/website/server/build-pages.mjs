// Stage only browser-facing assets; never publish server/test source.
import { mkdir, readdir, copyFile, unlink } from "node:fs/promises";
import { fileURLToPath } from "node:url";

const root = new URL("../", import.meta.url);
const output = new URL(".pages-static/", root);
await mkdir(new URL("assets/", output), { recursive: true });
const publicFile = name => /^[\w-]+\.(html|css|js)$/.test(name) || name === "_routes.json";
const sourceFiles = new Set();
for (const file of await readdir(root, { withFileTypes: true })) {
  if (file.isFile() && publicFile(file.name)) {
    sourceFiles.add(file.name);
    await copyFile(new URL(file.name, root), new URL(file.name, output));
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
  if (file.isFile() && /^[\w-]+\.jpg$/.test(file.name)) {
    screenshotNames.add(file.name);
    await copyFile(new URL(file.name, screenshots), new URL(file.name, stagedScreenshots));
  }
}
for (const file of await readdir(stagedScreenshots, { withFileTypes: true })) {
  if (file.isFile() && /^[\w-]+\.jpg$/.test(file.name) && !screenshotNames.has(file.name)) {
    await unlink(new URL(file.name, stagedScreenshots));
  }
}
console.log("Pages static output: " + fileURLToPath(output));
