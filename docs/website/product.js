"use strict";

(() => {
  // Keep older topic bookmarks pointed at the matching compact guide chapters.
  const oldTopics = {
    "feature-search": "feature-search", filters: "features", "result-count": "features",
    "feature-list": "features", demos: "scripts-guide", parameters: "scripts-guide",
    faq: "faq", terminal: "terminal-guide", scripts: "scripts-guide",
    editor: "editor", execution: "console-step", launcher: "launcher",
    device: "feature-device", projection: "presets", recording: "presets",
    video: "feature-video", palette: "feature-colors", runtime: "runtime", python: "python",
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

  // Keep the first example visible until the controls are ready.
  for (const group of document.querySelectorAll(".preview-switch, .launcher-tabs, .step-tabs")) {
    const buttons = [...group.querySelectorAll("button")];
    const panels = buttons.map(button => document.getElementById(button.getAttribute("aria-controls")));
    buttons.forEach((button, index) => button.addEventListener("click", () => {
      buttons.forEach((item, i) => {
        item.setAttribute("aria-pressed", String(i === index));
        panels[i].hidden = i !== index;
      });
    }));
    group.hidden = false;
  }
})();
