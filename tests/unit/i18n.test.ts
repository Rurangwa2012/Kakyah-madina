import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { messages } from "@/i18n/messages";

function flatten(tree: unknown, prefix = ""): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [key, value] of Object.entries(tree as Record<string, unknown>)) {
    const path = prefix ? `${prefix}.${key}` : key;
    if (typeof value === "string") out[path] = value;
    else Object.assign(out, flatten(value, path));
  }
  return out;
}

function sourceFiles(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    return statSync(path).isDirectory() ? sourceFiles(path) : /\.tsx?$/.test(name) ? [path] : [];
  });
}

const en = flatten(messages.en);

describe("translations", () => {
  for (const locale of ["ar", "ms"] as const) {
    it(`${locale} has every English key and no extra keys`, () => {
      const other = flatten(messages[locale]);
      expect(Object.keys(en).filter((key) => !(key in other))).toEqual([]);
      expect(Object.keys(other).filter((key) => !(key in en))).toEqual([]);
    });

    it(`${locale} has no empty strings`, () => {
      const other = flatten(messages[locale]);
      expect(Object.entries(other).filter(([, text]) => text.trim() === "").map(([key]) => key)).toEqual([]);
    });
  }

  it("every literal t(\"...\") key used in the app exists", () => {
    const missing = new Set<string>();
    for (const file of sourceFiles(join(__dirname, "../../src"))) {
      const text = readFileSync(file, "utf8");
      for (const match of text.matchAll(/\bt\("([a-zA-Z0-9_.]+)"/g)) {
        if (!(match[1] in en)) missing.add(`${match[1]} (${file.split("/src/")[1]})`);
      }
    }
    expect([...missing]).toEqual([]);
  });
});
