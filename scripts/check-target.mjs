// Called under lockf by scripts/check. Exact reserves crate names per app path.
// Let Exact itself claim the slot before releasing the lock, so concurrent
// checks in different worktrees cannot both start with the same empty target.
import { existsSync, readFileSync, realpathSync } from "node:fs";
import { basename, join } from "node:path";

const [pool, app] = process.argv.slice(2);
const dir = realpathSync(app);
const name = basename(dir);
const { claimTargetCrates } = await import(join(process.env.EXACT, "scripts/cargo-check.mjs"));

let available;
for (let i = 0; ; i++) {
  const target = join(pool, String(i));
  const record = join(target, ".exact-crates", name);
  if (!existsSync(record)) {
    available ??= target;
    break;
  }
  const owner = readFileSync(record, "utf8").trim();
  if (owner === dir) {
    available = target;
    break;
  }
  // Prefer this worktree's warm slot even if an earlier one has become free.
  if (!existsSync(join(owner, "app.contract"))) available ??= target;
}
claimTargetCrates(available, name, dir);
console.log(available);
