"use strict";

window.kompu = window.kompu || {};

kompu.statuses = ["backlog", "playing", "beaten", "completed", "dropped"];

kompu.when = function (value) {
  return new Date(value).toLocaleString();
};

kompu.api = async function (path, { method = "GET", body } = {}) {
  const options = {
    method,
    credentials: "same-origin",
    headers: { Accept: "application/json" },
  };
  if (body !== undefined) {
    options.headers["Content-Type"] = "application/json";
    options.body = JSON.stringify(body);
  }

  const res = await fetch(path, options);
  if (res.status === 401) {
    location.replace("/");
    throw new Error("Not logged in");
  }
  if (!res.ok) {
    let message = `Request failed (${res.status})`;
    try {
      const data = await res.json();
      if (data.error && data.error.message) {
        message = data.error.message;
      }
    } catch {
      // not a JSON error body, keep the generic message
    }
    const err = new Error(message);
    err.status = res.status;
    throw err;
  }
  if (res.status === 204) {
    return null;
  }
  return res.json();
};

// not every game has a 600x900 poster, so try the header image, then give up
kompu.loadPoster = function (img, entry, onFail) {
  let triedFallback = false;
  img.addEventListener("error", () => {
    if (entry.poster_fallback_url && !triedFallback) {
      triedFallback = true;
      // the header image is 460x215, keep its ratio
      img.removeAttribute("height");
      img.src = entry.poster_fallback_url;
    } else {
      onFail();
    }
  });
  img.src = entry.poster_url;
};

// Complete and Drop buttons for an active goal, with a place for the error
kompu.goalActions = function (goal, onDone) {
  const message = document.createElement("strong");
  message.hidden = true;
  const nodes = [];
  for (const [action, label] of [["complete", "Complete"], ["drop", "Drop"]]) {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = label;
    button.addEventListener("click", async () => {
      try {
        await kompu.api(`/api/goals/${goal.goal_id}/${action}`, { method: "POST" });
        await onDone();
      } catch (err) {
        message.textContent = err.message;
        message.hidden = false;
      }
    });
    nodes.push(" ", button);
  }
  nodes.push(" ", message);
  return nodes;
};
