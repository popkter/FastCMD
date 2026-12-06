"use strict";

(() => {
  const links = document.querySelectorAll("[data-tour-trigger]");
  if (!links.length || typeof HTMLDialogElement === "undefined" ||
      typeof HTMLDialogElement.prototype.showModal !== "function") return;

  const dialog = document.createElement("dialog");
  dialog.className = "tour-dialog";
  dialog.setAttribute("aria-labelledby", "tour-title");
  dialog.innerHTML = `
    <div class="tour-toolbar">
      <span id="tour-title" aria-live="polite"></span>
      <button class="tour-close" type="button" aria-label="关闭演示" autofocus>×</button>
    </div>
    <video controls playsinline preload="none" width="1280" height="720"></video>
    <div class="tour-footnote"><span>Windows 桌面实录 · 中文字幕</span><button class="tour-next" type="button" hidden></button><a download>保存短片</a></div>`;
  const player = dialog.querySelector("video");
  const title = dialog.querySelector("#tour-title");
  const download = dialog.querySelector("[download]");
  const closeButton = dialog.querySelector("button");
  const nextButton = dialog.querySelector(".tour-next");
  document.body.append(dialog);
  let opener;
  let nextFilm;

  function selectFilm(trigger) {
    const series = trigger.closest("[data-tour-series]");
    const films = series ? [...series.querySelectorAll("[data-tour-trigger]")] : [];
    nextFilm = films[films.indexOf(trigger) + 1];
    nextButton.hidden = !nextFilm;
    nextButton.textContent = nextFilm ? "下一段 · " + nextFilm.dataset.tourTitle + " →" : "";
    title.textContent = trigger.dataset.tourTitle;
    player.setAttribute("aria-label", title.textContent);
    download.href = trigger.href;
    if (player.src !== trigger.href) {
      const captions = document.createElement("track");
      captions.kind = "captions";
      captions.label = "简体中文";
      captions.srclang = "zh";
      captions.default = true;
      const captionsUrl = new URL(trigger.href);
      captionsUrl.pathname = captionsUrl.pathname.replace(/\.mp4$/i, ".zh.vtt");
      captions.src = captionsUrl.href;
      player.replaceChildren();
      if (location.protocol !== "file:" || !window.attachLocalTourCaptions) player.append(captions);
      const posterUrl = new URL(trigger.href);
      posterUrl.pathname = posterUrl.pathname.replace(/\.mp4$/i, "-poster.jpg");
      player.poster = trigger.querySelector("img")?.src || posterUrl.href;
      player.src = trigger.href;
      const film = new URL(trigger.href).pathname.split("/").pop().replace(/\.mp4$/i, "");
      window.attachLocalTourCaptions?.(player, film);
    }
  }
  function startFilm() {
    player.play().catch(() => { /* Native controls handle manual playback. */ });
  }
  function openTour(trigger) {
    if (dialog.open) return;
    opener = trigger;
    document.querySelectorAll("video").forEach(video => { if (video !== player) video.pause(); });
    selectFilm(trigger);
    dialog.showModal();
    document.documentElement.classList.add("tour-open");
    startFilm();
  }
  nextButton.addEventListener("click", () => {
    if (!nextFilm) return;
    selectFilm(nextFilm);
    if (nextButton.hidden) closeButton.focus();
    startFilm();
  });
  for (const link of links) {
    link.setAttribute("aria-haspopup", "dialog");
    link.addEventListener("click", event => {
      if (event.defaultPrevented || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      openTour(link);
    });
  }
  closeButton.addEventListener("click", () => dialog.close());
  dialog.addEventListener("click", event => {
    if (event.target !== dialog) return;
    const box = dialog.getBoundingClientRect();
    if (event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom) dialog.close();
  });
  dialog.addEventListener("close", () => {
    player.pause();
    player.currentTime = 0;
    document.documentElement.classList.remove("tour-open");
    opener?.focus({ preventScroll: true });
  });
  function followMovieBookmark() {
    if (window.location.hash === "#watch" && document.querySelector("#watch[data-tour-trigger]")) openTour(document.querySelector("#watch[data-tour-trigger]"));
  }
  window.addEventListener("hashchange", followMovieBookmark);
  followMovieBookmark();
})();
