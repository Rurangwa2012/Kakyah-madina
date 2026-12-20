import { beforeAll } from "vitest";
import { assertLocal, assertNotProduction } from "./helpers";

// Runs before every integration file: local host only, and never a database marked production.
beforeAll(async () => {
  assertLocal();
  await assertNotProduction();
});
