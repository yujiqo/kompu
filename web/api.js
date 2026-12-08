"use strict";

window.kompu = window.kompu || {};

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
