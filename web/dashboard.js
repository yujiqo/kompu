"use strict";

(function () {
  const error = document.getElementById("error");
  const content = document.getElementById("content");

  function row(label, value, max) {
    const tr = document.createElement("tr");
    const name = document.createElement("th");
    name.scope = "row";
    name.align = "left";
    name.textContent = label;
    tr.append(name);
    if (max !== undefined) {
      const cell = document.createElement("td");
      const bar = document.createElement("meter");
      bar.max = max || 1;
      bar.value = value;
      cell.append(bar);
      tr.append(cell);
    }
    const number = document.createElement("td");
    number.textContent = value;
    tr.append(number);
    return tr;
  }

  function fill(id, rows) {
    document.getElementById(id).replaceChildren(...rows);
    const empty = document.getElementById(`${id}-empty`);
    if (empty) {
      empty.hidden = rows.length > 0;
    }
  }

  async function load() {
    let data;
    try {
      data = await kompu.api("/api/dashboard");
    } catch (err) {
      error.textContent = err.message;
      error.hidden = false;
      return;
    }
    error.hidden = true;
    const t = data.totals;

    fill("totals", [
      row("Games", t.games_total),
      row("Hours played", t.hours_total),
      row("Achievements", `${t.achievements_unlocked} of ${t.achievements_total} (${t.achievement_percent}%)`),
    ]);

    fill(
      "statuses",
      ["backlog", "playing", "beaten", "completed", "dropped"].map((status) =>
        row(status, t[`games_${status}`], t.games_total),
      ),
    );

    const genres = data.hours_by_genre.slice(0, 10);
    const topHours = genres.length > 0 ? genres[0].total_hours : 0;
    fill(
      "genres",
      genres.map((genre) => row(genre.genre_name, genre.total_hours, topHours)),
    );

    const meta = data.metadata;
    const metadataLine = document.getElementById("metadata");
    metadataLine.textContent = `Genre data is still loading (${meta.games_with_metadata} of ${meta.games_total} games).`;
    metadataLine.hidden = meta.games_with_metadata >= meta.games_total;

    const mostInMonth = Math.max(0, ...data.goals_by_month.map((month) => month.achieved));
    fill(
      "months",
      data.goals_by_month.map((month) => row(month.month, month.achieved, mostInMonth)),
    );

    content.hidden = false;
  }

  document.addEventListener("kompu:synced", load);
  load();
})();
