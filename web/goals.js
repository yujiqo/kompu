"use strict";

(function () {
  const error = document.getElementById("error");

  function goalItem(goal) {
    const li = document.createElement("li");
    if (goal.entry_id) {
      const link = document.createElement("a");
      link.href = `/game.html?entry=${goal.entry_id}`;
      link.textContent = goal.game_title;
      li.append(link);
    } else {
      li.append(goal.game_title);
    }

    let text = ` - ${goal.goal_type}`;
    if (goal.title) {
      text += `: ${goal.title}`;
    }
    if (goal.achieved_at) {
      text += `, achieved ${new Date(goal.achieved_at).toLocaleString()}`;
    }
    li.append(text);

    if (goal.goal_type === "complete") {
      const bar = document.createElement("progress");
      bar.max = goal.achievements_total || 1;
      bar.value = goal.achievements_unlocked;
      li.append(
        " ",
        bar,
        ` ${goal.achievements_unlocked}/${goal.achievements_total} achievements (${goal.achievement_percent}%)`,
      );
    }

    if (goal.status === "active") {
      li.append(...kompu.goalActions(goal, load));
    }
    return li;
  }

  async function load() {
    try {
      const goals = await kompu.api("/api/goals");
      for (const status of ["active", "achieved", "dropped"]) {
        const group = goals.filter((goal) => goal.status === status);
        document.getElementById(status).replaceChildren(...group.map(goalItem));
        document.getElementById(`${status}-empty`).hidden = group.length > 0;
      }
      error.hidden = true;
    } catch (err) {
      error.textContent = err.message;
      error.hidden = false;
    }
  }

  document.addEventListener("kompu:synced", load);
  load();
})();
