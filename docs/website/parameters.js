"use strict";

(() => {
  const rules = {
    name: ["名称 · 表单标签", "名称就是表单中的字段标签。没有默认值时，需要在运行前填写。", "${名字}", "生成「名字」文本框，初始为空。"],
    type: ["@类型 · 控件形状", "类型决定表单的输入方式。省略 @类型 时，普通参数默认为单行文本。", "${数量@integer:3}", "生成整数框，默认值为 3。"],
    default: [":默认值 · 初始内容", "冒号后的内容是表单打开时的初始值。下拉和单选用它来声明选项。", "${名字:FastCMD}", "省略 @text，仍生成文本框，初始值为 FastCMD。"]
  };
  const parts = [...document.querySelectorAll("[data-part]")];
  for (const part of parts) part.addEventListener("click", () => {
    for (const other of parts) other.setAttribute("aria-pressed", String(other === part));
    ["#part-title", "#part-description", "#part-example", "#part-note"].forEach((id, i) => {
      document.querySelector(id).textContent = rules[part.dataset.part][i];
    });
  });

  const cards = [...document.querySelectorAll(".param-card")];
  const tabs = [...document.querySelectorAll("[data-type]")];
  const filters = [...document.querySelectorAll("[data-category]")];
  const typeList = document.querySelector("#type-list");
  const count = document.querySelector("#type-count");
  const position = document.querySelector("#type-position");
  const previous = document.querySelector("[data-prev]");
  const next = document.querySelector("[data-next]");
  let active = tabs[0];
  const visibleTabs = () => tabs.filter(tab => !tab.hidden);

  function revealActiveTab() {
    // On narrow screens keep the selected pill inside its own scroll region.
    if (typeList.scrollWidth <= typeList.clientWidth) return;
    const listRect = typeList.getBoundingClientRect();
    const tabRect = active.getBoundingClientRect();
    if (tabRect.left < listRect.left) typeList.scrollLeft += tabRect.left - listRect.left - 8;
    else if (tabRect.right > listRect.right) typeList.scrollLeft += tabRect.right - listRect.right + 8;
  }

  function activate(tab, focus = false) {
    active = tab;
    for (const other of tabs) {
      const selected = other === tab;
      other.setAttribute("aria-selected", String(selected));
      other.tabIndex = selected ? 0 : -1;
    }
    // Keep each form mounted so edits, validation and selections survive navigation.
    for (const card of cards) card.hidden = card.dataset.demo !== tab.dataset.type;
    const visible = visibleTabs();
    const index = visible.indexOf(tab);
    const focused = document.activeElement;
    count.textContent = "显示 " + visible.length + " 种控件";
    position.textContent = (index + 1) + " / " + visible.length;
    previous.disabled = index === 0;
    next.disabled = index === visible.length - 1;
    if (focus || (focused === previous && previous.disabled) ||
        (focused === next && next.disabled)) tab.focus({ preventScroll: true });
    revealActiveTab();
  }

  for (const tab of tabs) {
    tab.addEventListener("click", () => activate(tab));
    tab.addEventListener("keydown", event => {
      const visible = visibleTabs();
      const index = visible.indexOf(tab);
      let target;
      switch (event.key) {
        case "ArrowUp":
        case "ArrowLeft": target = visible[(index + visible.length - 1) % visible.length]; break;
        case "ArrowDown":
        case "ArrowRight": target = visible[(index + 1) % visible.length]; break;
        case "Home": target = visible[0]; break;
        case "End": target = visible[visible.length - 1]; break;
        default: return;
      }
      event.preventDefault();
      activate(target, true);
    });
  }
  for (const filter of filters) filter.addEventListener("click", () => {
    const category = filter.dataset.category;
    for (const other of filters) other.setAttribute("aria-pressed", String(filter === other));
    for (const tab of tabs) tab.hidden = category !== "all" && tab.dataset.group !== category;
    activate(active.hidden ? visibleTabs()[0] : active);
  });
  function move(offset) {
    const visible = visibleTabs();
    const target = visible[visible.indexOf(active) + offset];
    if (target) activate(target);
  }
  previous.addEventListener("click", () => move(-1));
  next.addEventListener("click", () => move(1));
  const narrow = window.matchMedia("(max-width: 860px)");
  function updateOrientation() {
    typeList.setAttribute("aria-orientation", narrow.matches ? "horizontal" : "vertical");
    revealActiveTab();
  }
  narrow.addEventListener("change", updateOrientation);
  updateOrientation();
  activate(active);

  function validation(field, value) {
    if (field.validity?.badInput) return field.dataset.kind === "integer" ? "请输入整数。" : "请输入有效数值。";
    if (field.required && !value.trim()) return "此项必填。";
    if (field.dataset.kind === "integer" && !/^[+-]?\d+$/.test(value)) return "请输入整数，不能包含小数。";
    if (field.dataset.kind === "number" && (!/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$/.test(value) || !Number.isFinite(Number(value)))) return "请输入有效数值。";
    return "";
  }

  for (const demo of document.querySelectorAll("[data-demo]")) {
    const form = demo.querySelector("form");
    const fields = [...form.querySelectorAll("[data-field]")];
    const template = demo.querySelector("[data-template]");
    const copy = demo.querySelector("[data-copy-template]");
    const copyLabel = copy.textContent;
    const reset = demo.querySelector("[data-reset]");
    const secretToggle = demo.querySelector("[data-secret-toggle]");
    const fieldFor = key => fields.find(field => field.dataset.field === key && (field.type !== "radio" || field.checked));
    const feedback = document.querySelector("#copy-feedback");
    let copyTimer;

    function render() {
      const values = new Map();
      for (const key of new Set(fields.map(field => field.dataset.field))) {
        const field = fieldFor(key);
        const value = field.type === "checkbox" ? String(field.checked) : field.value;
        const error = validation(field, value);
        const secret = field.dataset.kind === "secret";
        const label = field.type === "radio" ? field.dataset.labelText : field.selectedOptions?.[0]?.textContent;
        const errorNode = demo.querySelector('[data-error="' + key + '"]');
        if (errorNode) {
          errorNode.textContent = error;
          field.setAttribute("aria-invalid", String(Boolean(error)));
        }
        values.set(key, { value, error, secret, label });
      }
      for (const mark of demo.querySelectorAll("[data-value]")) {
        const { value, error, secret } = values.get(mark.dataset.value);
        mark.textContent = error ? (value ? "〈无效值〉" : "〈待填写〉") : secret ? "***" : value;
        mark.classList.toggle("missing", Boolean(error));
      }
      for (const node of demo.querySelectorAll("[data-state]")) node.textContent = values.get(node.dataset.state).value;
      for (const node of demo.querySelectorAll("[data-label]")) node.textContent = values.get(node.dataset.label).label;
      if (secretToggle) {
        const { error } = values.get("value");
        demo.querySelector("[data-secret-status]").textContent = error ? "等待填写示例值" : "原值已遮罩（仅演示）";
        demo.querySelector("[data-secret-console]").textContent = error ? "尚未填写令牌" : "Token 已加载：***";
      }
    }
    function hideSecret() {
      if (!secretToggle) return;
      fieldFor("value").type = "password";
      secretToggle.setAttribute("aria-pressed", "false");
      secretToggle.textContent = "显示";
    }
    form.addEventListener("input", render);
    form.addEventListener("change", render);
    form.addEventListener("submit", event => event.preventDefault());
    reset.addEventListener("click", () => { form.reset(); hideSecret(); render(); });
    copy.addEventListener("click", async () => {
      let message;
      try {
        await navigator.clipboard.writeText(template.textContent);
        message = "已复制";
      } catch {
        const range = document.createRange();
        range.selectNodeContents(template);
        const selection = window.getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
        message = "已选中，按 Ctrl+C";
      }
      copy.textContent = message;
      feedback.textContent = message;
      clearTimeout(copyTimer);
      copyTimer = setTimeout(() => { copy.textContent = copyLabel; }, 2500);
    });
    for (const step of demo.querySelectorAll("[data-step]")) step.addEventListener("click", () => {
      const field = fieldFor("value");
      const value = /^[+-]?\d+$/.test(field.value) ? BigInt(field.value) : 0n;
      field.value = String(value + BigInt(step.dataset.step));
      render();
    });
    for (const pick of demo.querySelectorAll("[data-pick]")) pick.addEventListener("click", () => {
      const field = fieldFor(pick.dataset.pick);
      const paths = pick.dataset.paths.split("|");
      field.value = paths[(paths.indexOf(field.value) + 1) % paths.length];
      render();
    });
    if (secretToggle) secretToggle.addEventListener("click", () => {
      const field = fieldFor("value");
      if (field.type === "text") hideSecret();
      else {
        field.type = "text";
        secretToggle.setAttribute("aria-pressed", "true");
        secretToggle.textContent = "隐藏";
      }
    });
    render();
  }
})();
