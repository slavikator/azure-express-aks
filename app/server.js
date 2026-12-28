const express = require("express");
const os = require("os");

const app = express();
const PORT = 3000;
const VERSION = process.env.APP_VERSION || "dev";
let ready = true;

app.get("/", (req, res) => {
  res.json({
    status: "success",
    message: "Hello from Express!",
    version: VERSION,
    pod: os.hostname(),
  });
});

app.get("/livez", (req, res) => {
  res.status(200).send("ok");
});

app.get("/readyz", (req, res) => {
  if (ready) {
    res.status(200).send("ready");
  } else {
    res.status(503).send("shutting down");
  }
});

const server = app.listen(PORT, "0.0.0.0", () => {
  console.log(`Express ${VERSION} listening on 0.0.0.0:${PORT}`);
});

process.on("SIGTERM", () => {
  console.log("SIGTERM received, shutting down");
  ready = false;
  server.close(() => {
    console.log("All connections closed, exiting");
    process.exit(0);
  });
});
