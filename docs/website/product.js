"use strict";

(() => {
  // Keep older topic bookmarks pointed at the matching compact guide chapters.
  const oldTopics = {
    "feature-search": "feature-search", filters: "features", "result-count": "features",
    "feature-list": "features", demos: "scripts-guide", parameters: "scripts-guide",
    faq: "faq", terminal: "terminal-guide", scripts: "scripts-guide",
    editor: "editor", execution: "console-step", launcher: "launcher",
    device: "feature-device", projection: "presets", recording: "presets",
    video: "presets", palette: "presets", runtime: "runtime", python: "python",
    backup: "backup", appearance: "appearance", updates: "feature-updates",
    presets: "presets", chapters: "install", films: "terminal-guide"
  };
  function routeBookmark() {
    const hash = location.hash.slice(1);
    if (Object.hasOwn(oldTopics, hash)) location.replace("guide.html#" + oldTopics[hash]);
    if (hash === "story") location.replace("parameters.html#types");
  }
  routeBookmark();
  addEventListener("hashchange", routeBookmark);

  const launcherText = {
    edge: "从屏幕边缘呼出脚本列表，再打开独立卡片。",
    decade: "卡包形态呈现脚本入口，独立卡片填写参数。",
    zio: "腰带 Dock 形态提供快捷入口，运行任务可在后台继续。"
  };
  const launchers = [...document.querySelectorAll("[data-launcher]")];
  launchers.forEach(button => button.addEventListener("click", () => {
    launchers.forEach(other => other.setAttribute("aria-pressed", String(other === button)));
    document.querySelector("#launcher-art").dataset.mode = button.dataset.launcher;
    document.querySelector("#launcher-description").textContent = launcherText[button.dataset.launcher];
  }));
  const steps = [...document.querySelectorAll("[data-step]")];
  steps.forEach(button => button.addEventListener("click", () => {
    steps.forEach(other => other.setAttribute("aria-pressed", String(other === button)));
    document.querySelectorAll("[data-step-panel]").forEach(panel => { panel.hidden = panel.dataset.stepPanel !== button.dataset.step; });
  }));
})();
