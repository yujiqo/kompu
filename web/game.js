"use strict";

(function () {
  const entryId = new URLSearchParams(location.search).get("entry");
  const error = document.getElementById("error");
  const missing = document.getElementById("missing");
  const game = document.getElementById("game");

  const poster = document.getElementById("poster");
  const title = document.getElementById("title");
  const details = document.getElementById("details");

  const statusSelect = document.getElementById("status");
  const statusError = document.getElementById("status-error");

  const goalForm = document.getElementById("goal-form");
  const goalType = document.getElementById("goal-type");
  const goalTitle = document.getElementById("goal-title");
  const goalTitleLabel = document.getElementById("goal-title-label");
  const goalError = document.getElementById("goal-error");
  const goalsEmpty = document.getElementById("goals-empty");
  const goalList = document.getElementById("goals");

  const noteForm = document.getElementById("note-form");
  const noteText = document.getElementById("note-text");
  const noteError = document.getElementById("note-error");
  const notesEmpty = document.getElementById("notes-empty");
  const noteList = document.getElementById("notes");

  const achievementsSummary = document.getElementById("achievements-summary");
  const achievementList = document.getElementById("achievements");

  let entry = null;

  function when(value) {
    return new Date(value).toLocaleString();
  }

  function showMessage(element, message) {
    element.textContent = message;
    element.hidden = !message;
  }

  function button(label, onClick) {
    const b = document.createElement("button");
    b.type = "button";
    b.textContent = label;
    b.addEventListener("click", onClick);
    return b;
  }

  function renderEntry() {
    document.title = `${entry.game_title} - kompu`;
    title.textContent = entry.game_title;
    statusSelect.value = entry.status;

    const rows = [
      ["Developer", entry.developer],
      ["Release date", entry.release_date || entry.release_date_raw],
      ["Genres", entry.genres.join(", ")],
      ["Platforms", entry.platforms.join(", ")],
      ["Hours played", entry.hours_played],
      ["Last played", entry.last_played_at && when(entry.last_played_at)],
    ];
    details.replaceChildren(
      ...rows.map(([label, value]) => {
        const li = document.createElement("li");
        li.textContent = `${label}: ${value || value === 0 ? value : "unknown"}`;
        return li;
      }),
    );
  }

  function showPoster() {
    if (!entry.poster_url) {
      return;
    }
    // same fallback as the library: poster, then header image, then nothing
    let triedFallback = false;
    poster.addEventListener("error", () => {
      if (entry.poster_fallback_url && !triedFallback) {
        triedFallback = true;
        poster.removeAttribute("height");
        poster.src = entry.poster_fallback_url;
      } else {
        poster.hidden = true;
      }
    });
    poster.src = entry.poster_url;
    poster.hidden = false;
  }

  async function loadEntry() {
    entry = await kompu.api(`/api/library/${entryId}`);
    renderEntry();
  }

  statusSelect.addEventListener("change", async () => {
    const wanted = statusSelect.value;
    statusSelect.value = entry.status;
    showMessage(statusError, "");
    try {
      entry = await kompu.api(`/api/library/${entryId}`, {
        method: "PATCH",
        body: { status: wanted },
      });
      renderEntry();
    } catch (err) {
      showMessage(statusError, err.message);
    }
  });

  // goals

  function goalItem(goal) {
    const li = document.createElement("li");
    let text = goal.goal_type;
    if (goal.title) {
      text += `: ${goal.title}`;
    }
    text += ` - ${goal.status}`;
    if (goal.achieved_at) {
      text += ` on ${when(goal.achieved_at)}`;
    }
    if (goal.goal_type === "complete") {
      text += ` (${goal.achievements_unlocked}/${goal.achievements_total} achievements)`;
    }
    li.append(text);

    if (goal.status === "active") {
      const message = document.createElement("strong");
      message.hidden = true;
      const act = (action) => async () => {
        try {
          await kompu.api(`/api/goals/${goal.goal_id}/${action}`, { method: "POST" });
          // completing a beat or complete goal changes the game's status
          await Promise.all([loadGoals(), loadEntry()]);
        } catch (err) {
          showMessage(message, err.message);
        }
      };
      li.append(" ", button("Complete", act("complete")), " ", button("Drop", act("drop")), " ", message);
    }
    return li;
  }

  async function loadGoals() {
    const goals = await kompu.api(`/api/library/${entryId}/goals`);
    goalList.replaceChildren(...goals.map(goalItem));
    goalsEmpty.hidden = goals.length > 0;
  }

  function updateGoalTitle() {
    const custom = goalType.value === "custom";
    // a hidden required input would block the submit
    goalTitle.disabled = !custom;
    goalTitleLabel.hidden = !custom;
  }

  goalType.addEventListener("change", updateGoalTitle);

  goalForm.addEventListener("submit", async (event) => {
    event.preventDefault();
    showMessage(goalError, "");
    try {
      await kompu.api(`/api/library/${entryId}/goals`, {
        method: "POST",
        body: {
          goal_type: goalType.value,
          title: goalTitle.disabled ? null : goalTitle.value.trim() || null,
        },
      });
      goalTitle.value = "";
      await loadGoals();
    } catch (err) {
      showMessage(goalError, err.message);
    }
  });

  // notes

  function noteBody(text) {
    // no CSS, so keep line breaks with <br> elements
    const p = document.createElement("p");
    text.split("\n").forEach((line, i) => {
      if (i > 0) {
        p.append(document.createElement("br"));
      }
      p.append(line);
    });
    return p;
  }

  function noteItem(note) {
    const li = document.createElement("li");
    const meta = document.createElement("small");
    meta.textContent = note.updated_at
      ? `${when(note.created_at)}, edited ${when(note.updated_at)}`
      : when(note.created_at);
    const message = document.createElement("strong");
    message.hidden = true;

    function view() {
      const editButton = button("Edit", edit);
      const deleteButton = button("Delete", () => {
        const confirmLine = document.createElement("span");
        confirmLine.append(
          "Delete this note? ",
          button("Yes, delete", remove),
          " ",
          button("No", view),
        );
        actions.replaceChildren(confirmLine);
      });
      const actions = document.createElement("p");
      actions.append(editButton, " ", deleteButton, " ", message);
      li.replaceChildren(meta, noteBody(note.notes), actions);
    }

    function edit() {
      const textarea = document.createElement("textarea");
      textarea.rows = 4;
      textarea.cols = 60;
      textarea.maxLength = 10000;
      textarea.value = note.notes;
      const actions = document.createElement("p");
      actions.append(button("Save", save), " ", button("Cancel", view), " ", message);
      li.replaceChildren(meta, document.createElement("br"), textarea, actions);
      textarea.focus();

      async function save() {
        try {
          await kompu.api(`/api/notes/${note.id}`, {
            method: "PATCH",
            body: { notes: textarea.value },
          });
          showMessage(message, "");
          await loadNotes();
        } catch (err) {
          showMessage(message, err.message);
        }
      }
    }

    async function remove() {
      try {
        await kompu.api(`/api/notes/${note.id}`, { method: "DELETE" });
        await loadNotes();
      } catch (err) {
        view();
        showMessage(message, err.message);
      }
    }

    view();
    return li;
  }

  async function loadNotes() {
    const notes = await kompu.api(`/api/library/${entryId}/notes`);
    noteList.replaceChildren(...notes.map(noteItem));
    notesEmpty.hidden = notes.length > 0;
  }

  noteForm.addEventListener("submit", async (event) => {
    event.preventDefault();
    showMessage(noteError, "");
    try {
      await kompu.api(`/api/library/${entryId}/notes`, {
        method: "POST",
        body: { notes: noteText.value },
      });
      noteText.value = "";
      await loadNotes();
    } catch (err) {
      showMessage(noteError, err.message);
    }
  });

  // achievements

  function achievementItem(achievement) {
    const li = document.createElement("li");
    const icon = achievement.unlocked ? achievement.icon_url : achievement.icon_gray_url;
    if (icon) {
      const img = document.createElement("img");
      img.alt = "";
      img.loading = "lazy";
      img.width = 32;
      img.height = 32;
      img.src = icon;
      li.append(img, " ");
    }

    const name = document.createElement("strong");
    const secret = achievement.hidden && !achievement.unlocked;
    name.textContent = secret
      ? "Hidden achievement"
      : achievement.name || achievement.api_name;
    li.append(name);

    if (!secret && achievement.description) {
      li.append(` - ${achievement.description}`);
    }
    li.append(
      achievement.unlocked_at
        ? ` (unlocked ${when(achievement.unlocked_at)})`
        : achievement.unlocked
          ? " (unlocked)"
          : " (locked)",
    );
    return li;
  }

  async function loadAchievements() {
    const achievements = await kompu.api(`/api/library/${entryId}/achievements`);
    // unlocked first, newest unlock on top
    achievements.sort((a, b) => {
      if (a.unlocked !== b.unlocked) {
        return a.unlocked ? -1 : 1;
      }
      return (b.unlocked_at || "").localeCompare(a.unlocked_at || "");
    });
    const unlocked = achievements.filter((a) => a.unlocked).length;
    if (achievements.length === 0) {
      achievementsSummary.textContent = "This game has no achievements, or they haven't been loaded yet.";
    } else {
      const percent = Math.round((unlocked / achievements.length) * 1000) / 10;
      achievementsSummary.textContent = `${unlocked} of ${achievements.length} unlocked (${percent}%)`;
    }
    achievementList.replaceChildren(...achievements.map(achievementItem));
  }

  async function start() {
    if (!entryId) {
      missing.hidden = false;
      return;
    }
    try {
      await loadEntry();
    } catch (err) {
      if (err.status === 404 || err.status === 400) {
        missing.hidden = false;
      } else {
        showMessage(error, err.message);
      }
      return;
    }
    showPoster();
    updateGoalTitle();
    game.hidden = false;
    try {
      await Promise.all([loadGoals(), loadNotes(), loadAchievements()]);
    } catch (err) {
      showMessage(error, err.message);
    }
  }

  document.addEventListener("kompu:synced", () => {
    if (entry) {
      Promise.all([loadEntry(), loadGoals(), loadAchievements()]).catch((err) =>
        showMessage(error, err.message),
      );
    }
  });

  start();
})();
