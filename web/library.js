"use strict";

(function () {
  const statuses = ["backlog", "playing", "beaten", "completed", "dropped"];
  const columns = 6;
  const tabs = document.getElementById("tabs");
  const list = document.getElementById("list");
  const empty = document.getElementById("empty");
  const error = document.getElementById("error");

  const requested = new URLSearchParams(location.search).get("status");
  const status = statuses.includes(requested) ? requested : null;

  for (const value of [null, ...statuses]) {
    const label = value || "all";
    if (value === status) {
      const current = document.createElement("strong");
      current.textContent = label;
      tabs.append(current, " ");
      continue;
    }
    const tab = document.createElement("a");
    tab.href = value ? `/library.html?status=${value}` : "/library.html";
    tab.textContent = label;
    tabs.append(tab, " ");
  }

  function poster(entry) {
    const img = document.createElement("img");
    img.alt = entry.game_title;
    img.title = entry.game_title;
    img.loading = "lazy";
    img.width = 200;
    img.height = 300;
    // not every game has a 600x900 poster, so try the header image, then show the title
    let triedFallback = false;
    img.addEventListener("error", () => {
      if (entry.poster_fallback_url && !triedFallback) {
        triedFallback = true;
        // the header image is 460x215, keep its ratio
        img.removeAttribute("height");
        img.src = entry.poster_fallback_url;
      } else {
        img.replaceWith(entry.game_title);
      }
    });
    img.src = entry.poster_url;
    return img;
  }

  function cell(entry) {
    const td = document.createElement("td");
    const link = document.createElement("a");
    link.href = `/game.html?entry=${entry.entry_id}`;
    link.append(entry.poster_url ? poster(entry) : entry.game_title);
    td.append(link);
    return td;
  }

  function rows(entries) {
    const result = [];
    for (let i = 0; i < entries.length; i += columns) {
      const tr = document.createElement("tr");
      tr.append(...entries.slice(i, i + columns).map(cell));
      result.push(tr);
    }
    return result;
  }

  async function load() {
    const path = status ? `/api/library?status=${status}` : "/api/library";
    try {
      const entries = await kompu.api(path);
      error.hidden = true;
      list.replaceChildren(...rows(entries));
      if (entries.length === 0) {
        empty.textContent = status
          ? `No ${status} games.`
          : "No games yet. Use Sync now to import your Steam library.";
      }
      empty.hidden = entries.length > 0;
    } catch (err) {
      error.textContent = err.message;
      error.hidden = false;
    }
  }

  document.addEventListener("kompu:synced", load);
  load();
})();
