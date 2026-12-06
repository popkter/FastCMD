"use strict";

(() => {
  const chapterLinks = [...document.querySelectorAll(".guide-toc a")];
  const chapters = chapterLinks.map(link => document.getElementById(link.hash.slice(1)));
  function highlightChapter() {
    const current = chapters.filter(chapter => chapter.getBoundingClientRect().top <= 175).pop() || chapters[0];
    chapterLinks.forEach((link, index) => {
      if (chapters[index] === current) link.setAttribute("aria-current", "location");
      else link.removeAttribute("aria-current");
    });
  }
  window.addEventListener("scroll", highlightChapter, { passive: true });
  window.addEventListener("hashchange", highlightChapter);
  highlightChapter();

  const catalog = document.querySelector("#feature-list");
  const search = document.querySelector("#feature-search");
  const features = [...catalog.querySelectorAll("details")];
  const count = document.querySelector("#result-count");
  function updateFeatures() {
    const words = search.value.toLocaleLowerCase().trim().split(/\s+/).filter(Boolean);
    let visible = 0;
    for (const feature of features) {
      const content = feature.textContent.toLocaleLowerCase();
      feature.hidden = !words.every(word => content.includes(word));
      if (!feature.hidden) visible++;
    }
    count.textContent = visible ? visible + " 项功能" : "没有匹配的功能，请试试其他关键词。";
  }
  function revealFeature() {
    const target = document.getElementById(window.location.hash.slice(1));
    if (!features.includes(target)) return;
    if (target.hidden) {
      search.value = "";
      updateFeatures();
    }
    target.open = true;
    target.scrollIntoView();
  }
  document.querySelector(".catalog-tools").hidden = false;
  search.addEventListener("input", updateFeatures);
  window.addEventListener("hashchange", revealFeature);
  updateFeatures();
  revealFeature();

  const dialog = document.querySelector(".screenshot-dialog");
  if (typeof dialog.showModal !== "function") return;
  const image = dialog.querySelector("img");
  const title = dialog.querySelector("#screenshot-title");
  const original = dialog.querySelector("[data-screenshot-original]");
  let opener;
  for (const link of document.querySelectorAll("[data-screenshot]")) {
    link.setAttribute("aria-haspopup", "dialog");
    link.addEventListener("click", event => {
      if (event.defaultPrevented || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      if (dialog.open) return;
      opener = link;
      image.src = link.href;
      image.alt = link.querySelector("img").alt;
      title.textContent = image.alt;
      original.href = link.href;
      dialog.showModal();
      document.documentElement.classList.add("screenshot-open");
    });
  }
  dialog.querySelector("[data-screenshot-close]").addEventListener("click", () => dialog.close());
  dialog.addEventListener("click", event => {
    if (event.target !== dialog) return;
    const box = dialog.getBoundingClientRect();
    if (event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom) dialog.close();
  });
  dialog.addEventListener("close", () => {
    document.documentElement.classList.remove("screenshot-open");
    opener?.focus({ preventScroll: true });
  });
})();
