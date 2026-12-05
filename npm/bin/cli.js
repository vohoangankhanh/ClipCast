#!/usr/bin/env node
"use strict";

const https = require("https");
const fs = require("fs");
const path = require("path");
const os = require("os");
const crypto = require("crypto");
const { execFileSync } = require("child_process");

if (process.platform !== "darwin") {
  console.error("ClipCast only supports macOS (darwin).");
  process.exit(1);
}

const pkg = require("../package.json");
const version = pkg.version;
const appDest = "/Applications/ClipCast.app";

function resolveRepo() {
  if (process.env.CLIPCAST_REPO) {
    return process.env.CLIPCAST_REPO;
  }
  const url = (pkg.repository && pkg.repository.url) || "";
  const match = url.match(/github\.com[:/]([^/]+\/[^/.]+)(?:\.git)?/i);
  if (match) {
    return match[1];
  }
  console.error(
    "Missing GitHub repository URL in package.json. Set CLIPCAST_REPO=owner/repo or publish via GitHub Actions."
  );
  process.exit(1);
}

function downloadBuffer(url, redirectsLeft = 5) {
  return new Promise((resolve, reject) => {
    https
      .get(url, { headers: { "User-Agent": "clipcast-mac-installer" } }, (res) => {
        if (
          res.statusCode >= 300 &&
          res.statusCode < 400 &&
          res.headers.location &&
          redirectsLeft > 0
        ) {
          res.resume();
          return resolve(downloadBuffer(res.headers.location, redirectsLeft - 1));
        }
        if (res.statusCode !== 200) {
          res.resume();
          return reject(new Error(`HTTP ${res.statusCode} for ${url}`));
        }
        const chunks = [];
        res.on("data", (chunk) => chunks.push(chunk));
        res.on("end", () => resolve(Buffer.concat(chunks)));
      })
      .on("error", reject);
  });
}

async function install() {
  const repo = resolveRepo();
  const zipName = `ClipCast-${version}-universal.zip`;
  const baseUrl = `https://github.com/${repo}/releases/download/v${version}`;

  console.log(`Downloading ClipCast v${version} from ${repo}...`);
  const [zipBuf, sumsBuf] = await Promise.all([
    downloadBuffer(`${baseUrl}/${zipName}`),
    downloadBuffer(`${baseUrl}/SHA256SUMS.txt`).catch(() => null),
  ]);

  if (sumsBuf) {
    const sumsText = sumsBuf.toString("utf8");
    const line = sumsText.split(/\r?\n/).find((l) => l.includes(zipName));
    if (line) {
      const expected = line.trim().split(/\s+/)[0];
      const actual = crypto.createHash("sha256").update(zipBuf).digest("hex");
      if (expected !== actual) {
        throw new Error(`SHA256 mismatch! Expected ${expected}, got ${actual}`);
      }
      console.log("SHA256 verified.");
    }
  }

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "clipcast-"));
  const zipPath = path.join(tmpDir, zipName);
  const extractDir = path.join(tmpDir, "extracted");
  fs.mkdirSync(extractDir, { recursive: true });
  fs.writeFileSync(zipPath, zipBuf);

  try {
    execFileSync("/usr/bin/ditto", ["-xk", zipPath, extractDir], { stdio: "inherit" });
    const builtApp = path.join(extractDir, "ClipCast.app");
    if (!fs.existsSync(builtApp)) {
      throw new Error("ClipCast.app not found in archive.");
    }
    try {
      execFileSync("/usr/bin/pkill", ["-x", "ClipCast"]);
    } catch (_) {
      // Not running
    }
    fs.rmSync(appDest, { recursive: true, force: true });
    execFileSync("/usr/bin/ditto", [builtApp, appDest], { stdio: "inherit" });
    execFileSync("/usr/bin/open", ["-a", appDest]);
    console.log(`Installed and launched: ${appDest}`);
    console.log(
      "Tip: Grant Accessibility permission to ClipCast in System Settings -> Privacy & Security -> Accessibility for auto-paste and Cmd+Space -> Cmd+4."
    );
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function uninstall() {
  try {
    execFileSync("/usr/bin/pkill", ["-x", "ClipCast"]);
  } catch (_) {}
  if (fs.existsSync(appDest)) {
    fs.rmSync(appDest, { recursive: true, force: true });
    console.log(`Removed ${appDest}`);
  } else {
    console.log("ClipCast.app is not installed.");
  }
}

const cmd = process.argv[2] || "install";
if (cmd === "uninstall") {
  uninstall();
} else if (cmd === "install") {
  install().catch((err) => {
    console.error("Install failed:", err.message);
    process.exit(1);
  });
} else {
  console.log("Usage: clipcast [install|uninstall]");
}
