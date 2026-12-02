// accent switcher (stored per browser behind the palette button in #tabs),
// search placeholder label, and per-group collapse locking
(() => {
  const ACCENTS = {
    teal: ["#16a085", "#1abc9c"],
    blue: ["#3b6fd4", "#6796e6"],
    amber: ["#b7862a", "#c79a3a"],
    violet: ["#8e5bb5", "#c586c0"],
  };
  const COLLAPSIBLE = new Set(["admin", "arr-stack"]);
  const KEY = "homepage.accent";

  let current = localStorage.getItem(KEY);
  if (!(current in ACCENTS)) current = "teal";

  const applyAccent = () => {
    const [a, b] = ACCENTS[current];
    document.documentElement.style.setProperty("--accent", a);
    document.documentElement.style.setProperty("--accent-2", b);
  };
  applyAccent();

  const closeMenu = () => {
    const toggle = document.querySelector("#tabs .accent-toggle");
    if (toggle) toggle.setAttribute("aria-expanded", "false");
  };

  // attach global close handlers once (outside mount) to avoid leaking on re-render
  document.addEventListener("click", (event) => {
    const menu = document.querySelector("#tabs .accent-menu");
    if (menu && !menu.contains(event.target)) closeMenu();
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape") closeMenu();
  });

  const mount = () => {
    // homepage's search widget has no placeholder option
    const search = document.querySelector(".information-widget-search input");
    if (search && search.placeholder !== "Web search…") {
      search.placeholder = "Web search…";
      search.setAttribute("aria-label", "Web search");
    }

    // lock collapse on non-admin service groups (including keyboard activation)
    for (const btn of document.querySelectorAll(".services-group > button")) {
      const name = btn
        .querySelector(".service-group-name")
        ?.textContent?.trim()
        .toLowerCase();
      if (name && !COLLAPSIBLE.has(name) && !btn.disabled) {
        btn.disabled = true;
        btn.tabIndex = -1;
      }
    }

    const tabs = document.getElementById("tabs");
    if (!tabs || tabs.querySelector(".accent-menu")) return;

    const menu = document.createElement("div");
    menu.className = "accent-menu";

    const toggle = document.createElement("button");
    toggle.type = "button";
    toggle.className = "accent-toggle";
    toggle.setAttribute("aria-label", "accent colour");
    toggle.setAttribute("aria-expanded", "false");
    toggle.innerHTML =
      '<svg viewBox="0 0 512 512" aria-hidden="true"><path fill="currentColor" d="m441 336.2-.06-.05c-9.93-9.18-22.78-11.34-32.16-12.92l-.69-.12c-9.05-1.49-10.48-2.5-14.58-6.17-2.44-2.17-5.35-5.65-5.35-9.94s2.91-7.77 5.34-9.94l30.28-26.87c25.92-22.91 40.2-53.66 40.2-86.59s-14.25-63.68-40.2-86.6c-35.89-31.59-85-49-138.37-49C223.72 48 162 71.37 116 112.11c-43.87 38.77-68 90.71-68 146.24s24.16 107.47 68 146.23c21.75 19.24 47.49 34.18 76.52 44.42a266.2 266.2 0 0 0 86.87 15h1.81c61 0 119.09-20.57 159.39-56.4 9.7-8.56 15.15-20.83 15.34-34.56.21-14.17-5.37-27.95-14.93-36.84M112 208a32 32 0 1 1 32 32 32 32 0 0 1-32-32m40 135a32 32 0 1 1 32-32 32 32 0 0 1-32 32m40-199a32 32 0 1 1 32 32 32 32 0 0 1-32-32m64 271a48 48 0 1 1 48-48 48 48 0 0 1-48 48m72-239a32 32 0 1 1 32-32 32 32 0 0 1-32 32"/></svg>';

    const box = document.createElement("div");
    box.className = "accent-switch";
    box.setAttribute("role", "radiogroup");
    box.setAttribute("aria-label", "accent colour");

    toggle.addEventListener("click", () =>
      toggle.setAttribute(
        "aria-expanded",
        String(toggle.getAttribute("aria-expanded") !== "true"),
      ),
    );

    for (const [name, [a, b]] of Object.entries(ACCENTS)) {
      const button = document.createElement("button");
      button.type = "button";
      button.title = name;
      button.setAttribute("role", "radio");
      button.setAttribute("aria-label", name);
      button.setAttribute("aria-checked", String(name === current));
      button.style.setProperty("--a", a);
      button.style.setProperty("--b", b);
      button.addEventListener("click", () => {
        current = name;
        localStorage.setItem(KEY, name);
        applyAccent();
        for (const other of box.children)
          other.setAttribute("aria-checked", String(other.title === name));
      });
      box.append(button);
    }

    menu.append(toggle, box);
    tabs.append(menu);
  };

  let queued = false;
  new MutationObserver(() => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(() => {
      queued = false;
      mount();
    });
  }).observe(document.body, { childList: true, subtree: true });
  mount();
})();
