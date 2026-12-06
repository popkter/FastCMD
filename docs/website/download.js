"use strict";

(() => {
  const cards = [...document.querySelectorAll("[data-edition]")];
  const status = document.querySelector("#release-status");
  const fallback = document.querySelector(".download-fallback");
  const unavailable = "当前未启用站内下载中转，或服务暂不可用。本地静态预览可运行 node docs/website/server/download-proxy.mjs；正式站点可部署 Cloudflare Pages Functions。也可使用下方备用通道。";

  function sizeText(bytes) {
    return bytes >= 1024 ** 2 ? (bytes / 1024 ** 2).toFixed(1).replace(/\.0$/, "") + " MB" :
      Math.max(1, Math.round(bytes / 1024)) + " KB";
  }
  function setUnavailable(message) {
    status.textContent = message;
    fallback.open = true;
    for (const card of cards) card.querySelector("[data-edition-size]").textContent = "暂不可用";
  }
  for (const card of cards) {
    const link = card.querySelector("[data-download]");
    const check = card.querySelector("[data-checksum]");
    const panel = card.querySelector(".checksum-panel");
    const value = card.querySelector("[data-checksum-value]");
    const copy = card.querySelector("[data-copy-checksum]");
    const note = card.querySelector("[data-checksum-status]");
    check.setAttribute("aria-expanded", "false");
    link.addEventListener("click", event => {
      if (link.getAttribute("aria-disabled") === "true") {
        event.preventDefault();
        fallback.open = true;
      }
    });
    check.addEventListener("click", async () => {
      if (!panel.hidden) {
        panel.hidden = true;
        check.setAttribute("aria-expanded", "false");
        check.textContent = "查看 SHA-256 校验";
        return;
      }
      panel.hidden = false;
      check.setAttribute("aria-expanded", "true");
      check.textContent = "收起 SHA-256 校验";
      check.disabled = true;
      copy.hidden = true;
      value.textContent = "";
      note.textContent = "正在读取校验值…";
      try {
        const response = await fetch("/downloads/latest/" + card.dataset.edition + ".sha256", { cache: "no-store" });
        if (!response.ok) throw new Error("Checksum unavailable");
        const text = (await response.text()).trim();
        const match = /^([a-f0-9]{64})\s+\*?([^\r\n]+)$/i.exec(text);
        if (!match || match[2] !== link.download) throw new Error("Invalid checksum");
        value.textContent = match[1].toLowerCase();
        note.textContent = "与本地文件计算出的 SHA-256 比对即可。";
        copy.hidden = false;
      } catch {
        note.textContent = "暂时无法读取校验值，请稍后再试，或使用备用通道。";
      } finally {
        check.disabled = false;
      }
    });
    copy.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(value.textContent);
        note.textContent = "已复制 SHA-256。";
      } catch {
        const range = document.createRange();
        range.selectNodeContents(value);
        const selection = window.getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
        note.textContent = "已选中校验值，按 Ctrl+C 复制。";
      }
    });
  }

  async function loadRelease() {
    if (location.protocol === "file:") return setUnavailable(unavailable);
    try {
      const response = await fetch("/api/release", { cache: "no-store" });
      if (!response.ok) throw new Error("Release unavailable");
      const release = await response.json();
      if (typeof release.version !== "string" || !release.editions ||
          !Number.isFinite(Date.parse(release.publishedAt))) throw new Error("Invalid release");
      const date = new Intl.DateTimeFormat("zh-CN", { dateStyle: "medium" }).format(new Date(release.publishedAt));
      document.querySelector("#release-version").textContent = "v" + release.version + (release.prerelease ? " · 预发行版" : "");
      document.querySelector("#release-date").textContent = "· 发布于 " + date;
      let available = 0;
      for (const card of cards) {
        const edition = release.editions[card.dataset.edition];
        const link = card.querySelector("[data-download]");
        const size = card.querySelector("[data-edition-size]");
        card.querySelector("[data-edition-version]").textContent = "v" + release.version + " · " + date;
        if (!edition || !Number.isSafeInteger(edition.size) || edition.size <= 0 || edition.name !== link.download) {
          size.textContent = "本次未发布";
          continue;
        }
        size.textContent = sizeText(edition.size);
        link.removeAttribute("aria-disabled");
        card.querySelector("[data-checksum]").disabled = false;
        available++;
      }
      if (!available) throw new Error("No editions");
      status.textContent = "下载从本站开始，无需跳转。";
    } catch {
      setUnavailable(unavailable);
    }
  }
  loadRelease();
})();
