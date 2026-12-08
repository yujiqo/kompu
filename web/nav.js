"use strict";

(function () {
  const nav = document.getElementById("nav");
  if (!nav) {
    return;
  }

  // after logout the back button can restore this page from the bfcache with
  // the old data, so reload it and let the API answer 401
  window.addEventListener("pageshow", (event) => {
    if (event.persisted) {
      location.reload();
    }
  });

  const links = document.createElement("nav");
  for (const [label, href] of [
    ["Library", "/library.html"],
    ["Goals", "/goals.html"],
    ["Dashboard", "/dashboard.html"],
    ["Sessions", "/sessions.html"],
  ]) {
    if (location.pathname === href) {
      const current = document.createElement("strong");
      current.textContent = label;
      links.append(current, " ");
      continue;
    }
    const link = document.createElement("a");
    link.href = href;
    link.textContent = label;
    links.append(link, " ");
  }

  const svgNs = "http://www.w3.org/2000/svg";
  const repoIcon = document.createElementNS(svgNs, "svg");
  repoIcon.setAttribute("viewBox", "0 0 16 16");
  repoIcon.setAttribute("width", "16");
  repoIcon.setAttribute("height", "16");
  repoIcon.setAttribute("aria-hidden", "true");
  const repoPath = document.createElementNS(svgNs, "path");
  repoPath.setAttribute(
    "d",
    "M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z",
  );
  repoIcon.append(repoPath);
  const repoLink = document.createElement("a");
  repoLink.href = "https://github.com/yujiqo/kompu";
  repoLink.title = "Source on GitHub";
  repoLink.setAttribute("aria-label", "Source on GitHub");
  repoLink.append(repoIcon);
  links.append(repoLink);

  const user = document.createElement("p");

  const avatar = document.createElement("img");
  avatar.alt = "";
  avatar.width = 32;
  avatar.height = 32;
  avatar.hidden = true;

  const name = document.createElement("span");

  const syncButton = document.createElement("button");
  syncButton.type = "button";
  syncButton.textContent = "Sync now";

  const logoutButton = document.createElement("button");
  logoutButton.type = "button";
  logoutButton.textContent = "Log out";

  const badge = document.createElement("strong");
  badge.hidden = true;

  user.append(avatar, " ", name, " ", syncButton, " ", logoutButton, " ", badge);
  nav.append(links, user, document.createElement("hr"));

  function showSyncing(syncing) {
    badge.textContent = "syncing";
    badge.hidden = !syncing;
    syncButton.disabled = syncing;
  }

  function showError(message) {
    badge.textContent = message;
    badge.hidden = false;
    syncButton.disabled = false;
  }

  kompu
    .api("/api/me")
    .then((me) => {
      name.textContent = me.display_name;
      if (me.avatar_url) {
        avatar.src = me.avatar_url;
        avatar.hidden = false;
      }
      if (me.syncing) {
        showSyncing(true);
      }
    })
    .catch((err) => console.error(err));

  const events = new EventSource("/api/sync/events");
  events.addEventListener("state", (event) => {
    showSyncing(JSON.parse(event.data).running);
  });
  events.addEventListener("progress", () => showSyncing(true));
  events.addEventListener("done", () => {
    showSyncing(false);
    document.dispatchEvent(new Event("kompu:synced"));
  });
  events.addEventListener("failed", (event) => {
    showError(JSON.parse(event.data).message);
  });

  syncButton.addEventListener("click", async () => {
    showSyncing(true);
    try {
      await kompu.api("/api/sync", { method: "POST" });
    } catch (err) {
      // 409 means a run is already active, the events show its progress
      if (err.status !== 409) {
        showError(err.message);
      }
    }
  });

  logoutButton.addEventListener("click", async () => {
    try {
      await kompu.api("/auth/logout", { method: "POST" });
      events.close();
      location.href = "/";
    } catch (err) {
      showError(err.message);
    }
  });
})();
