"use strict";

(function () {
  const list = document.getElementById("list");
  const error = document.getElementById("error");
  const allButton = document.getElementById("all");

  function when(value) {
    return new Date(value).toLocaleString();
  }

  function showError(message) {
    error.textContent = message;
    error.hidden = false;
  }

  function item(session) {
    const li = document.createElement("li");
    if (session.is_current) {
      const current = document.createElement("strong");
      current.textContent = "This device";
      li.append(current, " - ");
    }
    li.append(
      `${session.user_agent || "Unknown browser"}, logged in ${when(session.created_at)}, last seen ${when(session.last_seen_at)} `,
    );

    const logout = document.createElement("button");
    logout.type = "button";
    logout.textContent = "Log out";
    logout.addEventListener("click", async () => {
      try {
        await kompu.api(`/api/sessions/${session.id}`, { method: "DELETE" });
        if (session.is_current) {
          location.href = "/";
          return;
        }
        await load();
      } catch (err) {
        showError(err.message);
      }
    });
    li.append(logout);
    return li;
  }

  async function load() {
    try {
      const sessions = await kompu.api("/api/sessions");
      list.replaceChildren(...sessions.map(item));
      error.hidden = true;
    } catch (err) {
      showError(err.message);
    }
  }

  allButton.addEventListener("click", async () => {
    try {
      await kompu.api("/api/sessions", { method: "DELETE" });
      location.href = "/";
    } catch (err) {
      showError(err.message);
    }
  });

  load();
})();
