"use strict";

(() => {
  const root = document.documentElement;
  const theme = document.querySelector(".theme-toggle");
  let saved;
  try { saved = localStorage.getItem("fastcmd-site-theme"); } catch { /* file:// privacy restrictions */ }
  function setTheme(light) {
    root.dataset.theme = light ? "light" : "dark";
    if (!theme) return;
    theme.textContent = light ? "☾" : "☼";
    theme.setAttribute("aria-pressed", String(light));
    theme.setAttribute("aria-label", light ? "切换深色主题" : "切换浅色主题");
  }
  setTheme(saved === "light");
  window.addEventListener("storage", event => {
    if (event.key === "fastcmd-site-theme") setTheme(event.newValue === "light");
  });
  if (theme) {
    theme.hidden = false;
    theme.addEventListener("click", () => {
      const light = root.dataset.theme !== "light";
      setTheme(light);
      try { localStorage.setItem("fastcmd-site-theme", root.dataset.theme); } catch { /* optional persistence */ }
    });
  }

  const menu = document.querySelector(".menu-toggle");
  const nav = document.querySelector(".site-nav");
  if (menu && nav) {
    menu.hidden = false;
    const mobile = matchMedia("(max-width: 960px)");
    function toggle(open) {
      nav.dataset.collapsed = String(!open);
      menu.setAttribute("aria-expanded", String(open));
      menu.setAttribute("aria-label", open ? "收起导航" : "展开导航");
      menu.textContent = open ? "×" : "☰";
    }
    toggle(false);
    menu.addEventListener("click", () => toggle(menu.getAttribute("aria-expanded") !== "true"));
    nav.addEventListener("click", event => {
      if (mobile.matches && event.target.closest("a")) toggle(false);
    });
    nav.addEventListener("keydown", event => {
      if (event.key === "Escape" && mobile.matches) { toggle(false); menu.focus(); }
    });
    mobile.addEventListener("change", () => toggle(false));
  }

  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  if ("IntersectionObserver" in window && !motion.matches) {
    const observer = new IntersectionObserver(entries => {
      for (const entry of entries) if (entry.isIntersecting) {
        entry.target.classList.add("arrived");
        observer.unobserve(entry.target);
      }
    }, { threshold: 0.08 });
    document.querySelectorAll("[data-reveal]").forEach(el => observer.observe(el));
  }
  document.querySelectorAll("[data-spotlight]").forEach(card => {
    card.addEventListener("pointermove", event => {
      if (motion.matches || event.pointerType === "touch") return;
      const box = card.getBoundingClientRect();
      card.style.setProperty("--mx", (event.clientX - box.left) + "px");
      card.style.setProperty("--my", (event.clientY - box.top) + "px");
    });
    card.addEventListener("pointerleave", () => {
      card.style.removeProperty("--mx"); card.style.removeProperty("--my");
    });
  });
})();
