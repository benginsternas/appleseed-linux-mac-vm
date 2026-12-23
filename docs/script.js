(() => {
  const root = document.documentElement;
  const shell = document.getElementById("docc-shell");
  const sidebar = document.getElementById("docc-sidebar");
  const sidebarToggle = document.getElementById("sidebar-toggle");
  const themeToggle = document.getElementById("theme-toggle");
  const filterInput = document.getElementById("docc-filter");
  const filterShortcutBtn = document.getElementById("filter-shortcut-btn");
  const filterEmpty = document.getElementById("filter-empty");
  const navTree = document.getElementById("nav-tree");

  // 1. Theme toggle (Dark default, matching Apple DocC dark appearance)
  const storedTheme = localStorage.getItem("appleseed-docc-theme");
  if (storedTheme === "light" || storedTheme === "dark") {
    root.setAttribute("data-theme", storedTheme);
  }

  function isLightMode() {
    return root.getAttribute("data-theme") === "light";
  }

  function syncThemeButton() {
    if (!themeToggle) return;
    themeToggle.textContent = isLightMode() ? "Dark" : "Light";
    themeToggle.setAttribute("aria-label", isLightMode() ? "Switch to dark appearance" : "Switch to light appearance");
  }

  syncThemeButton();

  themeToggle?.addEventListener("click", () => {
    const next = isLightMode() ? "dark" : "light";
    root.setAttribute("data-theme", next);
    localStorage.setItem("appleseed-docc-theme", next);
    syncThemeButton();
  });

  // 2. Sidebar collapse (desktop) & drawer (mobile)
  const mobileMedia = window.matchMedia("(max-width: 960px)");

  sidebarToggle?.addEventListener("click", () => {
    if (mobileMedia.matches) {
      const open = sidebar?.classList.toggle("mobile-open");
      sidebarToggle.setAttribute("aria-expanded", String(Boolean(open)));
    } else {
      const collapsed = shell?.classList.toggle("sidebar-collapsed");
      sidebarToggle.setAttribute("aria-expanded", String(!collapsed));
    }
  });

  // Close mobile sidebar after selecting a nav item
  sidebar?.querySelectorAll("a").forEach((link) => {
    link.addEventListener("click", () => {
      if (mobileMedia.matches) {
        sidebar.classList.remove("mobile-open");
        sidebarToggle?.setAttribute("aria-expanded", "false");
      }
    });
  });

  // 3. Expand/collapse sidebar tree branches
  navTree?.querySelectorAll(".tree-toggle").forEach((btn) => {
    btn.addEventListener("click", (event) => {
      event.stopPropagation();
      const branch = btn.closest(".tree-branch");
      branch?.classList.toggle("expanded");
    });
  });

  // 4. Live DocC Filter ('/' keyboard shortcut + live tree filtering)
  const branches = Array.from(navTree?.querySelectorAll(".tree-branch") ?? []);

  function applyFilter(rawQuery) {
    const query = rawQuery.trim().toLowerCase();
    let visibleCount = 0;

    branches.forEach((branch) => {
      const branchKeywords = (branch.getAttribute("data-keywords") || "").toLowerCase();
      const branchTitle = (branch.querySelector(".tree-header .tree-label")?.textContent || "").toLowerCase();
      const childItems = Array.from(branch.querySelectorAll(".tree-children > li"));

      if (!query) {
        branch.classList.remove("tree-hidden");
        childItems.forEach((li) => li.classList.remove("tree-hidden"));
        visibleCount += 1;
        return;
      }

      const branchDirectMatch = branchTitle.includes(query) || branchKeywords.includes(query);
      let anyChildMatches = false;

      childItems.forEach((li) => {
        const link = li.querySelector("a");
        const text = (link?.textContent || "").toLowerCase();
        const kw = (link?.getAttribute("data-keywords") || "").toLowerCase();
        const matches = text.includes(query) || kw.includes(query) || branchDirectMatch;

        li.classList.toggle("tree-hidden", !matches);
        if (matches) anyChildMatches = true;
      });

      const showBranch = branchDirectMatch || anyChildMatches;
      branch.classList.toggle("tree-hidden", !showBranch);
      if (showBranch) {
        branch.classList.add("expanded");
        visibleCount += 1;
      }
    });

    if (filterEmpty) {
      filterEmpty.style.display = visibleCount === 0 ? "block" : "none";
    }
  }

  filterInput?.addEventListener("input", () => applyFilter(filterInput.value));

  filterShortcutBtn?.addEventListener("click", () => {
    filterInput?.focus();
    filterInput?.select();
  });

  document.addEventListener("keydown", (event) => {
    const target = event.target;
    const isTyping =
      target instanceof HTMLInputElement ||
      target instanceof HTMLTextAreaElement ||
      (target instanceof HTMLElement && target.isContentEditable);

    if (event.key === "/" && !isTyping && !event.metaKey && !event.ctrlKey && !event.altKey) {
      event.preventDefault();
      if (mobileMedia.matches) {
        sidebar?.classList.add("mobile-open");
      } else {
        shell?.classList.remove("sidebar-collapsed");
      }
      filterInput?.focus();
      filterInput?.select();
    } else if (event.key === "Escape" && document.activeElement === filterInput) {
      filterInput.value = "";
      applyFilter("");
      filterInput.blur();
    }
  });

  // 5. Copy buttons for code blocks
  document.querySelectorAll(".copy-btn").forEach((button) => {
    button.addEventListener("click", async () => {
      const code = button.closest(".code-block")?.querySelector("pre code")?.textContent ?? "";
      if (!code) return;

      try {
        await navigator.clipboard.writeText(code.trim());
        const prev = button.textContent;
        button.textContent = "Copied";
        button.classList.add("copied");
        setTimeout(() => {
          button.textContent = prev;
          button.classList.remove("copied");
        }, 1600);
      } catch {
        button.textContent = "Failed";
      }
    });
  });

  // 6. Scroll-spy active highlight in sidebar
  const navLinks = Array.from(sidebar?.querySelectorAll(".tree-row, .tree-header .tree-link") ?? []);
  const observedTargets = navLinks
    .map((link) => {
      const id = link.getAttribute("href")?.replace("#", "");
      const el = id ? document.getElementById(id) : null;
      return el ? { id, el, link } : null;
    })
    .filter(Boolean);

  if (observedTargets.length > 0 && "IntersectionObserver" in window) {
    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((e) => e.isIntersecting)
          .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);

        if (visible.length === 0) return;
        const activeId = visible[0].target.id;

        sidebar?.querySelectorAll(".tree-row.active, .tree-header.active").forEach((el) => {
          el.classList.remove("active");
        });

        const match = observedTargets.find((t) => t.id === activeId);
        if (!match) return;

        if (match.link.classList.contains("tree-row")) {
          match.link.classList.add("active");
          match.link.closest(".tree-branch")?.classList.add("expanded");
        } else {
          match.link.closest(".tree-header")?.classList.add("active");
        }
      },
      { rootMargin: "-64px 0px -68% 0px", threshold: 0 }
    );

    const uniqueElements = new Set(observedTargets.map((t) => t.el));
    uniqueElements.forEach((el) => observer.observe(el));
  }
})();
