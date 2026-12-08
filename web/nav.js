"use strict";

(function () {
  const nav = document.getElementById("nav");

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

  const repoIcon = document.createElement("img");
  repoIcon.src = "/github.svg";
  repoIcon.alt = "Source on GitHub";
  repoIcon.width = 16;
  repoIcon.height = 16;
  const repoLink = document.createElement("a");
  repoLink.href = "https://github.com/yujiqo/kompu";
  repoLink.title = "Source on GitHub";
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
