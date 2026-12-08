"use strict";

(async function () {
  // plain fetch instead of kompu.api, which would redirect a 401 back to this page
  try {
    const res = await fetch("/api/me", { credentials: "same-origin" });
    if (res.ok) {
      const me = await res.json();
      location.replace(me.steam_synced_at ? "/library.html" : "/sync.html");
      return;
    }
  } catch (err) {
    console.error(err);
  }

  if (new URLSearchParams(location.search).get("error") === "login") {
    document.getElementById("login-error").hidden = false;
  }
  document.getElementById("login").hidden = false;
})();
