/**
 * Runnable demo of the TS SDK downloadDir capability.
 *
 * It connects to an agent-drive server using AGENT_DRIVE_SERVER/AGENT_DRIVE_BASE +
 * AGENT_DRIVE_API_KEY env vars (or ~/.agent-drive/config), builds a small remote
 * directory tree, downloads it to a local temp dir via downloadDir,
 * verifies the round-trip, and cleans up both remote and local paths.
 *
 * Run it with:
 *
 *   npx tsx examples/download_dir.ts
 *
 * Set AGENT_DRIVE_SERVER and AGENT_DRIVE_API_KEY, or configure ~/.agent-drive/config.
 */
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { Client, AgentDriveError } from "../src/index.js";

const DEFAULT_SERVER = "http://127.0.0.1:9009";

function resolveClient(): Client {
  const client = Client.defaultClient();
  // If the constructor fell back to the default server and there is no
  // API key, the user hasn't configured credentials.
  if (client.baseURL() === DEFAULT_SERVER && !client.apiKey) {
    throw new AgentDriveError(
      "No credentials found. Set AGENT_DRIVE_SERVER/AGENT_DRIVE_BASE and AGENT_DRIVE_API_KEY, or configure ~/.agent-drive/config."
    );
  }
  return client;
}

async function main(): Promise<void> {
  const client = resolveClient();
  const root = `/sdk-download-dir-demo-${Date.now()}`;

  try {
    await run(client, root);
  } catch (err) {
    // Best-effort cleanup on failure.
    try {
      await client.removeAll(root + "/");
    } catch {
      // Ignore cleanup errors.
    }
    throw err;
  }
}

async function run(client: Client, root: string): Promise<void> {
  // 1. Build a remote directory tree:
  //   <root>/
  //     top.txt       "top content"
  //     sub/
  //       nested.txt  "nested content"
  //       deep/
  //         leaf.txt  "leaf content"
  //     empty/
  console.log(`Building remote tree at ${root}/`);
  await client.mkdir(root);
  await client.mkdir(`${root}/sub`);
  await client.mkdir(`${root}/sub/deep`);
  await client.mkdir(`${root}/empty`);
  await client.write(`${root}/top.txt`, new TextEncoder().encode("top content"));
  await client.write(`${root}/sub/nested.txt`, new TextEncoder().encode("nested content"));
  await client.write(`${root}/sub/deep/leaf.txt`, new TextEncoder().encode("leaf content"));

  // 2. Download the entire remote tree to a local temp directory.
  const localDir = fs.mkdtempSync(path.join(os.tmpdir(), "agent-drive-download-dir-demo-"));
  console.log(`Downloading ${root}/ → ${localDir}`);
  await client.downloadDir(root, localDir);

  // 3. Verify the round-trip.
  const wantFiles: Record<string, string> = {
    [path.join(localDir, "top.txt")]: "top content",
    [path.join(localDir, "sub", "nested.txt")]: "nested content",
    [path.join(localDir, "sub", "deep", "leaf.txt")]: "leaf content",
  };
  for (const [localPath, want] of Object.entries(wantFiles)) {
    const got = fs.readFileSync(localPath, "utf8");
    if (got !== want) {
      throw new AgentDriveError(`${localPath} = ${got}, want ${want}`);
    }
    console.log(`  ✓ ${localPath} → ${got}`);
  }
  const wantDirs = [
    localDir,
    path.join(localDir, "sub"),
    path.join(localDir, "sub", "deep"),
    path.join(localDir, "empty"),
  ];
  for (const d of wantDirs) {
    if (!fs.statSync(d).isDirectory()) {
      throw new AgentDriveError(`${d} is not a directory`);
    }
  }
  console.log(`  ✓ empty dir preserved: ${path.join(localDir, "empty")}`);

  // 4. Clean up remote and local.
  console.log(`Cleaning up remote tree ${root}/`);
  await client.removeAll(root + "/");
  console.log(`Cleaning up local dir ${localDir}`);
  fs.rmSync(localDir, { recursive: true });

  console.log("Done — downloadDir demo succeeded!");
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});