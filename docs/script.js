(() => {
  const root = document.documentElement;
  const themeToggle = document.getElementById("theme-toggle");
  const menuToggle = document.getElementById("menu-toggle");
  const sidebar = document.getElementById("sidebar");

  // Theme management
  const storedTheme = localStorage.getItem("appleseed-docs-theme");
  if (storedTheme === "light" || storedTheme === "dark") {
    root.setAttribute("data-theme", storedTheme);
  }

  function currentTheme() {
    const attr = root.getAttribute("data-theme");
    if (attr === "light" || attr === "dark") return attr;
    return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
  }

  function updateThemeButton() {
    if (!themeToggle) return;
    const isDark = currentTheme() === "dark";
    themeToggle.textContent = isDark ? "☀ Light" : "☾ Dark";
    themeToggle.setAttribute("aria-label", isDark ? "Switch to light mode" : "Switch to dark mode");
  }

  updateThemeButton();

  themeToggle?.addEventListener("click", () => {
    const next = currentTheme() === "dark" ? "light" : "dark";
    root.setAttribute("data-theme", next);
    localStorage.setItem("appleseed-docs-theme", next);
    updateThemeButton();
  });

  // Mobile sidebar drawer
  menuToggle?.addEventListener("click", () => {
    const isOpen = sidebar?.classList.toggle("open");
    menuToggle.setAttribute("aria-expanded", String(Boolean(isOpen)));
  });

  sidebar?.querySelectorAll(".nav-link").forEach((link) => {
    link.addEventListener("click", () => {
      sidebar.classList.remove("open");
      menuToggle?.setAttribute("aria-expanded", "false");
    });
  });

  // Copy buttons for code blocks
  document.querySelectorAll(".copy-btn").forEach((button) => {
    button.addEventListener("click", async () => {
      const block = button.closest(".code-block");
      const code = block?.querySelector("pre code")?.textContent ?? "";
      if (!code) return;

      try {
        await navigator.clipboard.writeText(code.trim());
        const original = button.textContent;
        button.textContent = "Copied";
        button.classList.add("copied");
        setTimeout(() => {
          button.textContent = original;
          button.classList.remove("copied");
        }, 1600);
      } catch {
        button.textContent = "Failed";
      }
    });
  });

  // Scroll-spy active section highlighting
  const navLinks = Array.from(document.querySelectorAll(".sidebar .nav-link"));
  const sections = navLinks
    .map((link) => {
      const id = link.getAttribute("href")?.replace("#", "");
      return id ? document.getElementById(id) : null;
    })
    .filter(Boolean);

  if (sections.length > 0 && "IntersectionObserver" in window) {
    const linkById = new Map(
      navLinks.map((link) => [link.getAttribute("href")?.replace("#", ""), link])
    );

    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((e) => e.isIntersecting)
          .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);

        if (visible.length > 0) {
          const activeId = visible[0].target.id;
          navLinks.forEach((l) => l.classList.remove("active"));
          linkById.get(activeId)?.classList.add("active");
        }
      },
      { rootMargin: "-76px 0px -65% 0px", threshold: 0 }
    );

    sections.forEach((section) => observer.observe(section));
  }
})();
