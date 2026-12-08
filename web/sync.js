"use strict";

(function () {
  const working = document.getElementById("working");
  const phase = document.getElementById("phase");
  const bar = document.getElementById("bar");
  const count = document.getElementById("count");
  const failed = document.getElementById("failed");
  const message = document.getElementById("message");

  const phases = {
    library: "Importing your library",
    achievements: "Loading achievements",
  };

  function fail(text) {
    events.close();
    message.textContent = text;
    working.hidden = true;
    failed.hidden = false;
  }

  // the backend reports a failed run only as an event, so listen before starting it
  const events = new EventSource("/api/sync/events");
  let started = false;

  events.addEventListener("state", async (event) => {
    // state comes again after every reconnect, start only once
    if (started) {
      return;
    }
    started = true;
    if (JSON.parse(event.data).running) {
      return;
    }
    try {
      await kompu.api("/api/sync", { method: "POST" });
    } catch (err) {
      // 409 means a run is already active, its events still come here
      if (err.status !== 409) {
        fail(err.message);
      }
    }
  });

  events.addEventListener("progress", (event) => {
    const data = JSON.parse(event.data);
    phase.textContent = phases[data.phase] || "Syncing";
    bar.max = Math.max(data.total, 1);
    bar.value = data.done;
    count.textContent = `${data.done} / ${data.total}`;
  });

  events.addEventListener("done", () => {
    events.close();
    location.replace("/library.html");
  });

  events.addEventListener("failed", (event) => {
    fail(JSON.parse(event.data).message);
  });

  events.addEventListener("error", () => {
    // a 401 or a stopped server closes the stream for good, other errors reconnect
    if (events.readyState === EventSource.CLOSED) {
      fail("Lost the connection to kompu. Are you still logged in?");
    }
  });

  document.getElementById("retry").addEventListener("click", () => location.reload());
})();
